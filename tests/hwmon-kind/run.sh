#!/usr/bin/env bash
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")"
[[ ${GITHUB_ACTIONS:-} == true && ${GITHUB_RUN_ID:-} =~ ^[0-9]+$ && ${GITHUB_RUN_ATTEMPT:-} =~ ^[0-9]+$ ]] || exit 2
cluster="hwmon-$GITHUB_RUN_ID-$GITHUB_RUN_ATTEMPT"
node="$cluster-control-plane"
[[ $(kubectl config current-context) == "kind-$cluster" ]]
[[ $(kind get nodes --name "$cluster") == "$node" ]]
[[ $(kubectl get nodes -o name) == "node/$node" ]]
out="$GITHUB_WORKSPACE/hwmon-results"
mkdir "$out"
cp collector.yaml "$out/"
kubectl version > "$out/version.txt"
kind version >> "$out/version.txt"
root=$(docker exec "$node" mktemp -d /var/tmp/hwmon.XXXXXXXX)
[[ $root =~ ^/var/tmp/hwmon\.[a-zA-Z0-9]+$ ]]
docker exec "$node" sh -eu -c '
  cd "$1"
  d=sys/devices/platform/test/hwmon/hwmon0
  mkdir -p sys/class/hwmon "$d"
  ln -s ../../devices/platform/test/hwmon/hwmon0 sys/class/hwmon/hwmon0
  echo coretemp > "$d/name"
  echo temp1 > "$d/temp1_label"
  echo 45000 > "$d/temp1_input"
  echo 100000 > "$d/temp1_max"
' sh "$root"

kubectl create namespace "$cluster"
k() { kubectl -n "$cluster" "$@"; }
capture() {
  k get pods -o wide > "$out/pods.txt" || true
  k get events > "$out/events.txt" || true
  if [[ -n ${mode:-} ]]; then
    k logs "ds/$mode" -c collector > "$out/$mode.log" || true
    k logs "ds/$mode" -c check > "$out/$mode-link.log" || true
  fi
}
trap capture EXIT
k create configmap config --from-file=collector.yaml
for mode in full class-only restored; do
  jq -n --arg mode "$mode" --arg root "$root" \
    -f daemonset.jq > "$out/$mode.json"
  k create -f "$out/$mode.json"
  k rollout status "ds/$mode" --timeout=120s
  pod=$(k get pod -l "scenario=$mode" -o json | jq -er 'if (.items|length)==1 then .items[0].metadata.name else error("Expected one pod") end')
  k get pod "$pod" -o json | jq -e '[.status.containerStatuses[] | {name,imageID}]' > "$out/$mode-images.json"
  k logs "$pod" -c check > "$out/$mode-link.log"
  # Read only complete lines; an in-flight write is not a complete OTLP request.
  for attempt in {1..30}; do
    k exec "$pod" -c observer -- sh -c 'if test -f /results/metrics.jsonl; then cat /results/metrics.jsonl; fi' |
      while IFS= read -r line; do printf '%s\n' "$line"; done > "$out/$mode.jsonl"
    if [[ $(wc -l < "$out/$mode.jsonl") -ge 3 ]]; then break; fi
    echo "Waiting for $mode samples ($attempt)"
    sleep 2
  done
  k get pod "$pod" -o json | jq -e 'all(.status.containerStatuses[]; .ready and .restartCount == 0)'
  jq -es --arg mode "$mode" -f check.jq "$out/$mode.jsonl"
  k logs "$pod" -c collector > "$out/$mode.log"
  k delete "ds/$mode" --wait=true --timeout=60s
  mode=
done
