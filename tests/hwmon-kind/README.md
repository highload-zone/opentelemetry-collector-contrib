# Linux hwmon mounts in a Kubernetes DaemonSet

This fork-only test runs Contrib 0.166.0 on a disposable, single-node kind cluster.
It checks Kubernetes volume layout and telemetry, not physical sensors or Helm defaults.

Run `bash tests/hwmon-kind/check-test.sh` with Bash and jq to test the manifests
and positive and negative OTLP examples without a cluster. Run
`shellcheck tests/hwmon-kind/*.sh` to lint the scripts.

The GitHub Actions workflow runs on a push affecting this test on
`test/hwmon-kind` in the highload-zone fork. Manual dispatch is also possible
once GitHub registers the workflow on the default branch. The runner needs
Docker, kind, kubectl and jq. Do not run the cluster script against an existing
cluster. The action creates a unique cluster and removes it in its post step.

Each DaemonSet gets a fresh results volume. The fixture lives under a unique
directory inside the kind node. No host sysfs writes or privileged Pods are needed.
The init container checks the same read-only mount as the Collector. The system
scraper uses the Pod's /proc for boot time, while hardware uses /hostfs/sys.
The exporter sends each scrape over loopback OTLP/gRPC to a second pipeline
which records OTLP JSON. No backend credentials are needed.

Full and restored mounts must emit 45 Cel and a high.degraded limit of 100 Cel
for coretemp_hwmon0_temp1. The class-only mount must expose the symlink without
its target and emit neither hardware metric. All cases require three distinct
system.uptime samples and no container restarts. A timeout is a failure.
Inspect the hwmon artifact for image IDs, manifests, link checks, metrics,
events and Collector logs. Do not interpret a successful fixture run as proof
that a particular physical machine exposes sensors.
