"""Reproducible greenhouse sensors with independent 1 Hz MQTT publication."""
import argparse
import json
import math
import os
import random
import re
import sys
import threading
import time

from mqtt_common import group_id, make_client, start_client


class TemperatureModel:
    def __init__(self, sensor, seed, period):
        if sensor not in ("sensor1", "sensor2") or not math.isfinite(period) or period <= 0:
            raise ValueError("invalid sensor or model period")
        self.sensor = sensor
        self.random = random.Random(seed)
        self.period = period
        self.temperature = 22.0
        self.heater = False

    def sample(self, n):
        if self.sensor == "sensor1":
            return 21 + 4 * math.sin(2 * math.pi * n / self.period) + self.random.gauss(0, 0.20)
        if self.temperature < 21.5:
            self.heater = True
        elif self.temperature > 23.0:
            self.heater = False
        observed = self.temperature + self.random.gauss(0, 0.10)
        self.temperature += 0.01 * (18.0 - self.temperature) + (0.08 if self.heater else 0)
        return observed


def settings(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--run", action="store_true", help="finite experiment run")
    parser.add_argument("--exp-id")
    parser.add_argument("--repeat", type=int)
    parser.add_argument("--profile", choices=("P0", "P1", "P2"))
    parser.add_argument("--qos", type=int)
    parser.add_argument("--count", type=int, default=120)
    parser.add_argument("--interval", type=float, default=1.0)
    parser.add_argument("--seed", type=int)
    args = parser.parse_args(argv)
    sensor = os.environ["SENSOR_ID"]
    if sensor not in ("sensor1", "sensor2") or os.environ["MQTT_USER"] != sensor:
        parser.error("SENSOR_ID and MQTT_USER must match sensor1 or sensor2")
    args.sensor = sensor
    args.group = group_id()
    args.period = float(os.environ.get("SENSOR_PERIOD_S", "600"))
    if not math.isfinite(args.period) or args.period <= 0 or not math.isfinite(args.interval) or args.interval <= 0:
        parser.error("period and interval must be finite positive numbers")
    args.seed = args.seed if args.seed is not None else int(os.environ["SENSOR_SEED"])
    args.qos = args.qos if args.qos is not None else int(os.environ.get("SENSOR_QOS", "1"))
    if args.qos not in (0, 1):
        parser.error("QoS must be 0 or 1")
    if args.run:
        if not args.exp_id or not re.fullmatch(r"[A-Za-z0-9_.-]{1,100}", args.exp_id):
            parser.error("--exp-id is required and must be a safe ID")
        if args.repeat not in (1, 2, 3) or args.profile is None or args.count <= 0:
            parser.error("--repeat 1..3, --profile P0/P1/P2 and positive --count are required")
    else:
        if any(v is not None for v in (args.exp_id, args.repeat, args.profile)):
            parser.error("experiment metadata requires --run")
        args.exp_id, args.repeat, args.profile = "live", 0, "live"
    return args


class Publisher:
    def __init__(self, client, qos):
        self.client = client
        self.qos = qos
        self.connected = threading.Event()
        self.lock = threading.Lock()
        self.pending = {}
        self.failed = 0

    def on_connect(self, client, userdata, flags, reason_code, properties):
        if reason_code.is_failure:
            self.connected.clear()
        else:
            self.connected.set()

    def on_disconnect(self, client, userdata, disconnect_flags, reason_code, properties):
        self.connected.clear()

    def emit(self, record):
        print(json.dumps(record, separators=(",", ":"), allow_nan=False), flush=True)

    def publish(self, payload):
        self.expire_pending()
        record = dict(payload, generated_at=time.time(), publish_rc=None, mid=None,
                      ack_at=None, ack_reason=None, status="generated")
        if not self.connected.is_set():
            record["status"] = "failed"
            self.failed += 1
            self.emit(record)
            return
        with self.lock:
            try:
                info = self.client.publish(
                    f"campus/{os.environ['GROUP_ID']}/{payload['sensor_id']}/temperature",
                    json.dumps(payload, separators=(",", ":"), allow_nan=False),
                    qos=self.qos, retain=False)
            except (OSError, ValueError, RuntimeError):
                record["status"] = "failed"
                self.failed += 1
                self.emit(record)
                return
            record["publish_rc"], record["mid"] = int(info.rc), info.mid
            if info.rc != 0:
                record["status"] = "failed"
                self.failed += 1
                self.emit(record)
            else:
                record["status"] = "submitted"
                self.pending[info.mid] = record

    def expire_pending(self, max_age=30):
        now = time.time()
        with self.lock:
            for mid, record in list(self.pending.items()):
                if now - record["generated_at"] < max_age:
                    continue
                self.pending.pop(mid)
                if self.qos == 1:
                    record["status"] = "failed"
                    self.failed += 1
                self.emit(record)

    def on_publish(self, client, userdata, mid, reason_code, properties):
        with self.lock:
            record = self.pending.pop(mid, None)
            if record is None:
                return
            if self.qos == 1:
                record["ack_at"] = time.time()
                record["ack_reason"] = reason_code.value
                record["status"] = "failed" if reason_code.is_failure else "acknowledged"
                if reason_code.is_failure:
                    self.failed += 1
            self.emit(record)

    def finish(self, timeout=15):
        deadline = time.monotonic() + timeout
        while time.monotonic() < deadline:
            with self.lock:
                if not self.pending:
                    return
            time.sleep(0.05)
        with self.lock:
            for record in self.pending.values():
                if self.qos == 1:
                    record["status"] = "failed"
                    self.failed += 1
                self.emit(record)
            self.pending.clear()


def run(args):
    model = TemperatureModel(args.sensor, args.seed, args.period)
    client = make_client(f"{args.group}-{args.sensor}-{os.getpid()}-{time.time_ns()}")
    publisher = Publisher(client, args.qos)
    client.on_connect = publisher.on_connect
    client.on_disconnect = publisher.on_disconnect
    client.on_publish = publisher.on_publish
    start_client(client)
    try:
        # A bounded connection wait precedes the production clock; an unavailable
        # broker still produces exactly count failed records in finite mode.
        publisher.connected.wait(timeout=20)
        start = time.monotonic()
        n = 0
        while not args.run or n < args.count:
            due = start + n * args.interval
            delay = due - time.monotonic()
            if delay > 0:
                time.sleep(delay)
            value = model.sample(n)
            payload = {"schema_version": 1, "exp_id": args.exp_id, "repeat": args.repeat,
                       "profile": args.profile, "qos": args.qos, "sensor_id": args.sensor,
                       "seq": n + 1, "sent_at": time.time(), "value": value}
            publisher.publish(payload)
            n += 1
        publisher.finish()
        return 1 if publisher.failed else 0
    finally:
        client.disconnect()
        client.loop_stop()


def main(argv=None):
    args = settings(argv)
    if not args.run and os.environ.get("SENSOR_AUTOSTART", "1") == "0":
        while True:
            time.sleep(3600)
    return run(args)


if __name__ == "__main__":
    sys.exit(main())
