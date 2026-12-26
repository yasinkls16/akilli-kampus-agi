import io
import json
import os
import sys
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import Mock, patch

sys.path.insert(0, str(Path(__file__).parent))
from sensor import Publisher, TemperatureModel, run, settings


class SensorTest(unittest.TestCase):
    def test_models_reproducible_and_distinct(self):
        first = TemperatureModel("sensor1", 101, 600)
        second = TemperatureModel("sensor1", 101, 600)
        thermostat = TemperatureModel("sensor2", 202, 600)
        a = [first.sample(i) for i in range(120)]
        b = [second.sample(i) for i in range(120)]
        c = [thermostat.sample(i) for i in range(120)]
        self.assertEqual(a, b)
        self.assertNotEqual(a, c)
        self.assertNotEqual(a[0], a[1])
        self.assertTrue(all(16 < v < 26 for v in a + c))

    def test_cli_modes_and_validation(self):
        env = {"GROUP_ID": "g02", "SENSOR_ID": "sensor1", "MQTT_USER": "sensor1",
               "SENSOR_SEED": "101", "SENSOR_PERIOD_S": "600", "SENSOR_QOS": "1"}
        with patch.dict(os.environ, env, clear=True):
            live = settings([])
            self.assertEqual((live.exp_id, live.repeat, live.profile), ("live", 0, "live"))
            finite = settings(["--run", "--exp-id", "g02-mqtt-P0-q1-r1-unique",
                               "--repeat", "1", "--profile", "P0", "--qos", "0",
                               "--count", "120", "--seed", "101"])
            self.assertEqual((finite.count, finite.qos, finite.seed), (120, 0, 101))
            with self.assertRaises(SystemExit), redirect_stdout(io.StringIO()):
                settings(["--run", "--exp-id", "bad id", "--repeat", "1", "--profile", "P0"])

    def test_records_once_and_ack_is_not_local_publish(self):
        payload = {"schema_version": 1, "exp_id": "x", "repeat": 1, "profile": "P0",
                   "qos": 1, "sensor_id": "sensor1", "seq": 1, "sent_at": 100.0, "value": 21.0}
        client = Mock()
        client.publish.return_value = SimpleNamespace(rc=0, mid=7)
        publisher = Publisher(client, 1)
        publisher.connected.set()
        output = io.StringIO()
        with patch.dict(os.environ, {"GROUP_ID": "g02"}), redirect_stdout(output):
            publisher.publish(payload)
            self.assertEqual(output.getvalue(), "")
            self.assertFalse(client.publish.call_args.kwargs["retain"])
            publisher.on_publish(client, None, 7, SimpleNamespace(value=0, is_failure=False), None)
            publisher.finish(timeout=0)
        rows = [json.loads(line) for line in output.getvalue().splitlines()]
        self.assertEqual(len(rows), 1)
        self.assertEqual((rows[0]["status"], rows[0]["ack_reason"]), ("acknowledged", 0))

    def test_failure_and_qos_zero(self):
        payload = {"schema_version": 1, "exp_id": "x", "repeat": 1, "profile": "P0",
                   "qos": 0, "sensor_id": "sensor1", "seq": 1, "sent_at": 100.0, "value": 21.0}
        client = Mock()
        client.publish.return_value = SimpleNamespace(rc=0, mid=8)
        publisher = Publisher(client, 0)
        output = io.StringIO()
        with patch.dict(os.environ, {"GROUP_ID": "g02"}), redirect_stdout(output):
            publisher.publish(payload)
            self.assertEqual(publisher.failed, 1)
            publisher.connected.set()
            publisher.publish(payload)
            publisher.on_publish(client, None, 8, None, None)
        rows = [json.loads(line) for line in output.getvalue().splitlines()]
        self.assertEqual((rows[0]["status"], rows[1]["status"]), ("failed", "submitted"))
        self.assertIsNone(rows[1]["ack_at"])

    def test_finite_run_generates_exact_count_without_ack_wait(self):
        client = Mock()
        mids = iter(range(1, 4))
        client.publish.side_effect = lambda *a, **kw: SimpleNamespace(rc=0, mid=next(mids))
        args = SimpleNamespace(sensor="sensor1", seed=101, period=600, group="g02",
                               qos=0, run=True, count=3, interval=0.001,
                               exp_id="test-P0-q0-r1", repeat=1, profile="P0")
        output = io.StringIO()
        original_finish = Publisher.finish
        with patch.dict(os.environ, {"GROUP_ID": "g02"}), \
             patch("sensor.make_client", return_value=client), \
             patch("sensor.start_client", side_effect=lambda c: c.on_connect(c, None, None, SimpleNamespace(is_failure=False), None)), \
             patch.object(Publisher, "finish", lambda self: original_finish(self, timeout=0)), \
             redirect_stdout(output):
            self.assertEqual(run(args), 0)
        rows = [json.loads(line) for line in output.getvalue().splitlines()]
        self.assertEqual([row["seq"] for row in rows], [1, 2, 3])
        self.assertTrue(all(row["status"] == "submitted" for row in rows))


if __name__ == "__main__":
    unittest.main()
