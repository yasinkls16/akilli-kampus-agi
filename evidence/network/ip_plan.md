| Servis | Ağ | IPv4 | Ağ geçidi |
|---|---|---|---|
| proxy | campus_backend | 10.77.30.10 | — (internal; Docker gateway yok) |
| proxy | campus_users | 10.77.10.10 | 10.77.10.1 |
| app1 | campus_backend | 10.77.30.11 | — (internal; Docker gateway yok) |
| app2 | campus_backend | 10.77.30.12 | — (internal; Docker gateway yok) |
| broker | campus_backend | 10.77.30.20 | — (internal; Docker gateway yok) |
| broker | campus_devices | 10.77.20.10 | 10.77.20.1 |
| collector | campus_backend | 10.77.30.30 | — (internal; Docker gateway yok) |
| sensor1 | campus_devices | 10.77.20.21 | 10.77.20.1 |
| sensor2 | campus_devices | 10.77.20.22 | 10.77.20.1 |
| client1 | campus_users | 10.77.10.21 | 10.77.10.1 |
| client2 | campus_users | 10.77.10.22 | 10.77.10.1 |
