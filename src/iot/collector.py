"""MQTT 5 subscriber: validate messages and append every valid delivery to CSV."""
import csv
import json
import logging
import math
import os
import re
import time
from pathlib import Path

from mqtt_common import connect_forever, group_id, make_client, sensor_topics

FIELDS = ("schema_version", "exp_id", "repeat", "profile", "publish_qos",
          "received_qos", "sensor_id", "seq", "sent_at", "recv_at",
          "latency_ms", "value", "topic", "success", "duplicate", "dup_flag")
READY = Path("/tmp/collector.subscribed")


def validate_payload(raw, topic, received_qos, group):
    try:
        value = json.loads(raw.decode("utf-8"), parse_constant=lambda _: (_ for _ in ()).throw(ValueError("non-finite JSON")))
    except (UnicodeError, ValueError) as exc:
        raise ValueError("invalid JSON") from exc
    if not isinstance(value, dict):
        raise ValueError("payload must be an object")
    required = {"schema_version", "exp_id", "repeat", "profile", "qos", "sensor_id", "seq", "sent_at", "value"}
    if set(value) != required:
        raise ValueError("payload fields differ from schema v1")
    sensor = value["sensor_id"]
    if type(sensor) is not str or sensor not in ("sensor1", "sensor2") or topic != f"campus/{group}/{sensor}/temperature":
        raise ValueError("topic/sensor mismatch")
    if type(value["schema_version"]) is not int or value["schema_version"] != 1:
        raise ValueError("unsupported schema")
    if type(value["seq"]) is not int or value["seq"] < 1:
        raise ValueError("invalid sequence")
    if type(value["repeat"]) is not int or value["repeat"] not in (0, 1, 2, 3):
        raise ValueError("invalid repeat")
    if type(value["exp_id"]) is not str or not re.fullmatch(r"[A-Za-z0-9_.-]{1,100}", value["exp_id"]):
        raise ValueError("invalid experiment ID")
    if type(value["profile"]) is not str or value["profile"] not in ("live", "P0", "P1", "P2"):
        raise ValueError("invalid profile")
    if type(value["qos"]) is not int or value["qos"] not in (0, 1) or value["qos"] > received_qos:
        raise ValueError("invalid QoS")
    for name in ("sent_at", "value"):
        if type(value[name]) not in (int, float) or not math.isfinite(value[name]):
            raise ValueError(f"invalid {name}")
    if value["sent_at"] <= 0:
        raise ValueError("invalid timestamp")
    return value


class CsvSink:
    def __init__(self, path):
        self.path = Path(path)
        self.path.parent.mkdir(parents=True, exist_ok=True)
        with self.path.open("a+", newline="", encoding="utf-8") as file:
            file.seek(0)
            header = next(csv.reader(file), None)
            if header is None:
                csv.writer(file).writerow(FIELDS)
            elif tuple(header) != FIELDS:
                raise ValueError("existing CSV header does not match schema")
        self.seen = set()

    def write(self, payload, topic, received_qos, dup_flag, recv_at):
        key = (payload["exp_id"], payload["sensor_id"], payload["seq"])
        duplicate = key in self.seen
        row = (payload["schema_version"], payload["exp_id"], payload["repeat"],
               payload["profile"], payload["qos"], received_qos, payload["sensor_id"],
               payload["seq"], payload["sent_at"], recv_at,
               1000 * (recv_at - payload["sent_at"]), payload["value"], topic,
               "true", str(duplicate).lower(), str(bool(dup_flag)).lower())
        with self.path.open("a", newline="", encoding="utf-8") as file:
            csv.writer(file).writerow(row)
        self.seen.add(key)


class CollectorCallbacks:
    def __init__(self, group, qos, sink, ready=READY):
        self.group = group
        self.qos = qos
        self.sink = sink
        self.ready = ready
        self.topics = sensor_topics(group)
        self.pending = None
        self.ready.unlink(missing_ok=True)

    def on_connect(self, client, userdata, flags, reason_code, properties):
        self.ready.unlink(missing_ok=True)
        self.pending = None
        if reason_code.is_failure:
            logging.error("MQTT connection refused: %s", reason_code)
            return
        result, mid = client.subscribe([(topic, self.qos) for topic in self.topics])
        if result != 0:
            logging.error("MQTT subscribe failed locally: %s", result)
            return
        self.pending = mid

    def on_subscribe(self, client, userdata, mid, reason_code_list, properties):
        if (mid != self.pending or len(reason_code_list) != len(self.topics)
                or any(code.is_failure or code.value < self.qos for code in reason_code_list)):
            self.ready.unlink(missing_ok=True)
            logging.error("MQTT SUBACK rejected: %s", reason_code_list)
            return
        self.ready.write_text("subscribed\n", encoding="ascii")
        self.pending = None
        logging.info("Collector subscribed to both topics")

    def on_disconnect(self, client, userdata, disconnect_flags, reason_code, properties):
        self.pending = None
        self.ready.unlink(missing_ok=True)
        logging.warning("MQTT disconnected: %s", reason_code)

    def on_message(self, client, userdata, message):
        recv_at = time.time()
        try:
            payload = validate_payload(message.payload, message.topic, message.qos, self.group)
            self.sink.write(payload, message.topic, message.qos, message.dup, recv_at)
        except ValueError as exc:
            logging.warning("Rejected MQTT payload on %s: %s", message.topic, exc)
        except OSError:
            self.ready.unlink(missing_ok=True)
            logging.exception("CSV write failed")
            raise


def main():
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    READY.unlink(missing_ok=True)
    group = group_id()
    qos = int(os.environ.get("SUB_QOS", "1"))
    if qos != 1:
        raise ValueError("SUB_QOS must be 1 to receive QoS 0 and 1 experiments")
    sink = CsvSink(os.environ.get("COLLECTOR_OUT", "/data/mqtt_messages.csv"))
    client = make_client(f"{group}-collector-{os.getpid()}-{time.time_ns()}")
    callbacks = CollectorCallbacks(group, qos, sink)
    client.on_connect = callbacks.on_connect
    client.on_subscribe = callbacks.on_subscribe
    client.on_disconnect = callbacks.on_disconnect
    client.on_message = callbacks.on_message
    try:
        connect_forever(client)
    finally:
        READY.unlink(missing_ok=True)


if __name__ == "__main__":
    main()
