import csv
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).parent))
from mqtt_probe import accepted, csv_count, csv_range


class ProbeTest(unittest.TestCase):
    def test_negative_tests_reject_transport_errors(self):
        result = {"connect_code": None, "puback_code": None, "tls_error": None,
                  "transport_error": "CONNACK timeout", "received": 0}
        for expected in ("auth-reject", "puback-denied", "tls-chain", "tls-hostname"):
            self.assertFalse(accepted(result, expected))
        result.update(connect_code=135, transport_error=None)
        self.assertTrue(accepted(result, "auth-reject"))
        result.update(connect_code=0, puback_code=135)
        self.assertTrue(accepted(result, "puback-denied"))
        result["puback_code"] = 0
        self.assertFalse(accepted(result, "puback-denied"))
        result.update(connect_code=None, puback_code=None, tls_error="chain")
        self.assertTrue(accepted(result, "tls-chain"))
        result["transport_error"] = "socket error"
        self.assertFalse(accepted(result, "tls-chain"))

    def test_csv_exact_identity_and_range(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / "data.csv"
            with path.open("w", newline="", encoding="utf-8") as file:
                writer = csv.DictWriter(file, fieldnames=("exp_id", "sensor_id", "seq"))
                writer.writeheader()
                writer.writerows([{"exp_id": "old", "sensor_id": "sensor1", "seq": 1},
                                  {"exp_id": "current", "sensor_id": "sensor1", "seq": 1},
                                  {"exp_id": "current", "sensor_id": "sensor1", "seq": 2}])
            self.assertEqual(csv_count(path, "current", "sensor1", 1), 1)
            self.assertEqual(csv_count(path, "current", "sensor2", 1), 0)
            self.assertEqual(csv_range(path, "current", "sensor1"), [1, 2])


if __name__ == "__main__":
    unittest.main()
