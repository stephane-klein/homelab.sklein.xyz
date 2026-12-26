# Zigbee

Zigbee environment monitoring for temperature and humidity sensors.

- UI: <https://zigbee2mqtt.sklein.internal> (internal Traefik + Authelia)
- Namespace: `zigbee`
- Chart: `sintef-mosquitto/mosquitto` 0.1.1 (`eclipse-mosquitto:2.0.22`)
- Chart: `zigbee2mqtt/zigbee2mqtt` 2.12.0 (`koenkk/zigbee2mqtt:2.12.0`, `mikefarah/yq:4.45.1`)

The architecture is Zigbee2MQTT (StatefulSet) → Mosquitto (Service) → Python
bridge (Deployment) → VictoriaMetrics. The Grafana dashboard is `Zigbee
Sensors`.

## Layout

- [`helmfile.yaml`](./helmfile.yaml) — two releases in namespace `zigbee`:
  `mosquitto` and `zigbee2mqtt`. The release names and the namespace match the
  legacy installation, so Helm reuses the existing releases.
- [`values.yaml`](./values.yaml) — Zigbee2MQTT values: serial port, adapter,
  MQTT server, ingress and resources.
- [`values-mosquitto.yaml`](./values-mosquitto.yaml) — Mosquitto values: auth
  disabled, ClusterIP Service on port 1883 and resources.
- [`mqtt-bridge/bridge.py`](./mqtt-bridge/bridge.py) — Python bridge that reads
  `zigbee2mqtt/#` from Mosquitto and writes `zigbee_temperature`,
  `zigbee_humidity` and `zigbee_battery` to VictoriaMetrics.
- [`mqtt-bridge/deployment.yaml`](./mqtt-bridge/deployment.yaml) — Deployment
  for the bridge. The ConfigMap `mqtt-bridge` is created by the deploy script.
- [`scripts/deploy.sh`](./scripts/deploy.sh) — apply the Helmfile, create the
  bridge ConfigMap, apply the bridge Deployment and wait for the pods.
- [`scripts/destroy.sh`](./scripts/destroy.sh) — delete the bridge, run
  `helmfile destroy` and delete the `zigbee` namespace.
- [`scripts/diff.sh`](./scripts/diff.sh) — show the Helm diff against the
  cluster.

The app has no secret, so it has no `fnox.toml` file.

## Dependencies

- Internal Traefik with the `traefik` ingress class.
- cert-manager and the `homelab-ca` ClusterIssuer.
- The `forwardauth-authelia` middleware from Authelia.
- VictoriaMetrics in namespace `victoria-metrics`.
- The SONOFF ZBDongle-E USB coordinator on `nuc-i7-gen11`. The StatefulSet
  mounts `/dev/serial/by-id/` from the host and runs on this node.
- The `local-path` StorageClass for the 1Gi Zigbee2MQTT data volume.

## Deploy

```sh
$ mise run //apps/zigbee:deploy
```

The deploy script ensures the namespace, applies the Helmfile, creates the
`mqtt-bridge` ConfigMap from the bridge script, applies the bridge Deployment
and waits for the Mosquitto and Zigbee2MQTT pods to be ready.

## Pair a sensor

1. Open <https://zigbee2mqtt.sklein.internal>.
2. Click **Permit Join**.
3. Hold the button on the back of the SNZB-02D for 5 seconds.
4. The sensor appears in the UI within a few seconds.
5. Disable Permit Join.

## Diff

```sh
$ mise run //apps/zigbee:diff
```

## Destroy

```sh
$ mise run //apps/zigbee:destroy
```

This command deletes the MQTT bridge, both Helm releases and the `zigbee`
namespace.
