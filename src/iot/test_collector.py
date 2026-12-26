import csv
import json
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).parent))
from collector import CsvSink, CollectorCallbacks, FIELDS, validate_payload


TOPIC = "campus/g02/sensor1/temperature"
PAYLOAD = {"schema_version": 1, "exp_id": "live", "repeat": 0,
           "profile": "live", "qos": 1, "sensor_id": "sensor1", "seq": 1,
           "sent_at": 100.5, "value": 21.4}


class CollectorTest(unittest.TestCase):
    def test_schema_rejects_bad_values(self):
        self.assertEqual(validate_payload(json.dumps(PAYLOAD).encode(), TOPIC, 1, "g02"), PAYLOAD)
        for change in ({"seq": True}, {"value": float("nan")}, {"sensor_id": "sensor2"},
                       {"qos": 2}, {"schema_version": 2}):
            with self.subTest(change=change), self.assertRaises(ValueError):
                validate_payload(json.dumps(PAYLOAD | change).encode(), TOPIC, 1, "g02")
        with self.assertRaises(ValueError):
            validate_payload(b"{bad", TOPIC, 1, "g02")

    def test_append_header_and_duplicate(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "data.csv"
            sink = CsvSink(path)
            sink.write(PAYLOAD, TOPIC, 1, False, 101)
            sink.write(PAYLOAD, TOPIC, 1, True, 102)
            CsvSink(path)
            with path.open(newline="", encoding="utf-8") as file:
                rows = list(csv.DictReader(file))
            self.assertEqual(path.read_text(encoding="utf-8").count("schema_version,exp_id"), 1)
            self.assertEqual(len(rows), 2)
            self.assertEqual((rows[0]["duplicate"], rows[1]["duplicate"]), ("false", "true"))
            self.assertEqual(rows[1]["dup_flag"], "true")
            self.assertAlmostEqual(float(rows[0]["latency_ms"]), 500)
            path.write_text("wrong,header\n", encoding="utf-8")
            with self.assertRaises(ValueError):
                CsvSink(path)

    def test_suback_disconnect_and_write_failure(self):
        with tempfile.TemporaryDirectory() as tmp:
            ready = Path(tmp) / "ready"
            sink = CsvSink(Path(tmp) / "data.csv")
            callbacks = CollectorCallbacks("g02", 1, sink, ready)
            client = Mock()
            client.subscribe.return_value = (0, 7)
            ok = SimpleNamespace(is_failure=False, value=1)
            low = SimpleNamespace(is_failure=False, value=0)
            bad = SimpleNamespace(is_failure=True, value=135)
            callbacks.on_connect(client, None, None, ok, None)
            self.assertEqual(len(client.subscribe.call_args.args[0]), 2)
            callbacks.on_subscribe(client, None, 7, [ok], None)
            self.assertFalse(ready.exists())
            callbacks.on_subscribe(client, None, 7, [ok, bad], None)
            self.assertFalse(ready.exists())
            callbacks.on_subscribe(client, None, 7, [ok, low], None)
            self.assertFalse(ready.exists())
            callbacks.on_subscribe(client, None, 7, [ok, ok], None)
            self.assertTrue(ready.exists())
            callbacks.on_disconnect(client, None, None, bad, None)
            self.assertFalse(ready.exists())
            callbacks.on_connect(client, None, None, ok, None)
            callbacks.on_subscribe(client, None, 7, [ok, ok], None)
            sink.write = Mock(side_effect=PermissionError("read-only output"))
            msg = SimpleNamespace(payload=json.dumps(PAYLOAD).encode(), topic=TOPIC, qos=1, dup=False)
            with self.assertRaises(PermissionError):
                callbacks.on_message(client, None, msg)
            self.assertFalse(ready.exists())


if __name__ == "__main__":
    unittest.main()
