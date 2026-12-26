"""Bounded MQTT 5 security probe. Emits one JSON result, never credentials."""
import argparse
import csv
import json
import os
import ssl
import sys
import threading
import uuid
from pathlib import Path


def csv_count(path, exp_id, sensor_id, seq):
    with Path(path).open(newline="", encoding="utf-8") as file:
        return sum(row["exp_id"] == exp_id and row["sensor_id"] == sensor_id
                   and int(row["seq"]) == seq for row in csv.DictReader(file))


def csv_range(path, exp_id, sensor_id):
    with Path(path).open(newline="", encoding="utf-8") as file:
        return sorted(int(row["seq"]) for row in csv.DictReader(file)
                      if row["exp_id"] == exp_id and row["sensor_id"] == sensor_id)


def probe(args):
    import paho.mqtt.client as mqtt
    from paho.mqtt.properties import Properties
    from paho.mqtt.packettypes import PacketTypes

    connected = threading.Event()
    published = threading.Event()
    subscribed = threading.Event()
    result = {"connect_code": None, "puback_code": None, "tls_error": None,
              "transport_error": None, "suback_codes": None, "received": 0}
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2,
                         client_id=f"probe-{uuid.uuid4().hex}", protocol=mqtt.MQTTv5)
    if not args.anonymous:
        password = args.password_override
        if password is None:
            password = Path(os.environ["MQTT_PASSWORD_FILE"]).read_text(encoding="utf-8").strip()
        client.username_pw_set(os.environ["MQTT_USER"], password)
    client.tls_set(ca_certs=args.ca, cert_reqs=ssl.CERT_REQUIRED)
    client.tls_insecure_set(False)

    def on_connect(client, userdata, flags, reason_code, properties):
        result["connect_code"] = reason_code.value
        connected.set()

    def on_publish(client, userdata, mid, reason_code, properties):
        result["puback_code"] = reason_code.value
        published.set()

    def on_message(client, userdata, message):
        result["received"] += 1

    def on_subscribe(client, userdata, mid, reason_codes, properties):
        result["suback_codes"] = [code.value for code in reason_codes]
        subscribed.set()

    client.on_connect = on_connect
    client.on_publish = on_publish
    client.on_message = on_message
    client.on_subscribe = on_subscribe
    properties = Properties(PacketTypes.CONNECT)
    properties.SessionExpiryInterval = 0
    try:
        client.connect(args.host, args.port, keepalive=10, clean_start=True, properties=properties)
        client.loop_start()
        if not connected.wait(args.timeout):
            result["transport_error"] = "CONNACK timeout"
        elif result["connect_code"] == 0 and args.topic:
            if args.subscribe:
                rc, _ = client.subscribe(args.topic, qos=1)
                if rc != 0:
                    result["transport_error"] = f"local subscribe rc={rc}"
                elif not subscribed.wait(args.timeout):
                    result["transport_error"] = "SUBACK timeout"
                else:
                    if args.ready_file:
                        Path(args.ready_file).write_text("subscribed\n", encoding="ascii")
                    threading.Event().wait(args.timeout)
            else:
                info = client.publish(args.topic, args.payload, qos=1, retain=False)
                if info.rc != 0:
                    result["transport_error"] = f"local publish rc={info.rc}"
                elif not published.wait(args.timeout):
                    result["transport_error"] = "PUBACK timeout"
    except ssl.SSLCertVerificationError as exc:
        result["tls_error"] = "hostname" if "hostname" in str(exc).lower() or "ip address mismatch" in str(exc).lower() else "chain"
    except (OSError, ssl.SSLError) as exc:
        result["transport_error"] = type(exc).__name__
    finally:
        if args.ready_file:
            Path(args.ready_file).unlink(missing_ok=True)
        client.disconnect()
        client.loop_stop()
    return result


def accepted(result, expected):
    if expected == "auth-reject":
        return result["connect_code"] in (134, 135) and result["tls_error"] is None and result["transport_error"] is None
    if expected == "puback-ok":
        return result["connect_code"] == 0 and result["puback_code"] == 0 and result["transport_error"] is None
    if expected == "puback-denied":
        return result["connect_code"] == 0 and result["puback_code"] == 135 and result["transport_error"] is None
    if expected in ("tls-chain", "tls-hostname"):
        return (result["tls_error"] == expected.removeprefix("tls-")
                and result["connect_code"] is None and result["transport_error"] is None)
    if expected == "no-delivery":
        return result["connect_code"] == 0 and result["suback_codes"] is not None and result["received"] == 0 and result["transport_error"] is None
    raise ValueError(expected)


def main(argv=None):
    parser = argparse.ArgumentParser()
    parser.add_argument("--expect", choices=("auth-reject", "puback-ok", "puback-denied", "tls-chain", "tls-hostname", "no-delivery"))
    parser.add_argument("--host", default=os.environ.get("MQTT_HOST", "broker"))
    parser.add_argument("--port", type=int, default=int(os.environ.get("MQTT_PORT", "8883")))
    parser.add_argument("--ca", default=os.environ.get("MQTT_CA_FILE", "/trust/mqtt-ca.crt"))
    parser.add_argument("--anonymous", action="store_true")
    parser.add_argument("--password-override")
    parser.add_argument("--topic")
    parser.add_argument("--payload", default="{}")
    parser.add_argument("--subscribe", action="store_true")
    parser.add_argument("--ready-file")
    parser.add_argument("--timeout", type=float, default=5)
    parser.add_argument("--csv-count", nargs=4, metavar=("PATH", "EXP_ID", "SENSOR", "SEQ"))
    parser.add_argument("--csv-range", nargs=3, metavar=("PATH", "EXP_ID", "SENSOR"))
    parser.add_argument("--count-expect", type=int)
    args = parser.parse_args(argv)
    if args.csv_count:
        path, exp_id, sensor, seq = args.csv_count
        count = csv_count(path, exp_id, sensor, int(seq))
        print(json.dumps({"count": count, "expected": args.count_expect}))
        return 0 if count == args.count_expect else 1
    if args.csv_range:
        path, exp_id, sensor = args.csv_range
        observed = csv_range(path, exp_id, sensor)
        expected = list(range(1, args.count_expect + 1))
        print(json.dumps({"count": len(observed), "expected": len(expected), "complete": observed == expected}))
        return 0 if observed == expected else 1
    if not args.expect:
        parser.error("--expect is required for network probes")
    if args.timeout <= 0 or args.timeout > 30:
        parser.error("timeout must be in (0,30]")
    result = probe(args)
    ok = accepted(result, args.expect)
    print(json.dumps({"expected": args.expect, "ok": ok, **result}))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
