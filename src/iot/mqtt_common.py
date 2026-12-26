"""Shared, hostname-verifying MQTT 5 connection settings."""
import os
import re
import ssl
from pathlib import Path


def group_id():
    value = os.environ["GROUP_ID"]
    if not re.fullmatch(r"g[0-9]{2}", value):
        raise ValueError("GROUP_ID must match gXX")
    return value


def sensor_topics(group):
    return [f"campus/{group}/{sensor}/temperature" for sensor in ("sensor1", "sensor2")]


def make_client(client_id):
    import paho.mqtt.client as mqtt

    username = os.environ["MQTT_USER"]
    password = Path(os.environ["MQTT_PASSWORD_FILE"]).read_text(encoding="utf-8").strip()
    if not password:
        raise ValueError("MQTT password is empty")
    ca_file = os.environ["MQTT_CA_FILE"]
    if not Path(ca_file).is_file():
        raise FileNotFoundError(ca_file)
    client = mqtt.Client(mqtt.CallbackAPIVersion.VERSION2, client_id=client_id,
                         protocol=mqtt.MQTTv5)
    client.username_pw_set(username, password)
    client.tls_set(ca_certs=ca_file, cert_reqs=ssl.CERT_REQUIRED)
    client.tls_insecure_set(False)
    client.reconnect_delay_set(min_delay=1, max_delay=10)
    return client


def connect_forever(client):
    """Clean start and zero session expiry apply to first and later connections."""
    from paho.mqtt.properties import Properties
    from paho.mqtt.packettypes import PacketTypes

    properties = Properties(PacketTypes.CONNECT)
    properties.SessionExpiryInterval = 0
    client.connect_async(os.environ.get("MQTT_HOST", "broker"),
                         int(os.environ.get("MQTT_PORT", "8883")),
                         clean_start=True, properties=properties)
    client.loop_forever(retry_first_connection=True)


def start_client(client):
    """Start a background MQTT loop so publication times do not wait for ACKs."""
    from paho.mqtt.properties import Properties
    from paho.mqtt.packettypes import PacketTypes

    properties = Properties(PacketTypes.CONNECT)
    properties.SessionExpiryInterval = 0
    client.connect_async(os.environ.get("MQTT_HOST", "broker"),
                         int(os.environ.get("MQTT_PORT", "8883")),
                         clean_start=True, properties=properties)
    client.loop_start()
