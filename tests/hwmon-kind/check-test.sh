#!/usr/bin/env bash
# Copyright The OpenTelemetry Authors
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
cd "$(dirname "$0")"

for mode in full class-only restored; do
  expected=/sys
  if [[ $mode == class-only ]]; then expected=/sys/class/hwmon; fi
  jq -n --arg mode "$mode" --arg root /fixture -f daemonset.jq |
    jq -e --arg expected "$expected" '
      .spec.template.spec |
      .volumes[0].hostPath == {path:("/fixture"+$expected),type:"Directory"} and
      .containers[0].volumeMounts[0] == {name:"fixture",mountPath:("/hostfs"+$expected),readOnly:true} and
      .initContainers[0].volumeMounts[0] == .containers[0].volumeMounts[0]
    ' >/dev/null
done

# These are wire-format examples, independent of the manifest and the checker.
samples=$(jq -nc '
  def metric($name; $unit; $value; $labels; $time):
    {name:$name,unit:$unit,gauge:{dataPoints:[{
      timeUnixNano:$time,asDouble:$value,
      attributes:($labels | to_entries | map({key,value:{stringValue:.value}}))
    }]}};
  {"hw.name":"coretemp","hw.sensor_location":"temp1",
   "hw.id":"coretemp_hwmon0_temp1","hw.parent":"coretemp_hwmon0"} as $labels |
  range(1;4) | (tostring + "000000000") as $t |
  {resourceMetrics:[{scopeMetrics:[{metrics:[
    metric("system.uptime";"s";120;{};$t),
    metric("hw.temperature";"Cel";45;$labels;$t),
    metric("hw.temperature.limit";"Cel";100;($labels+{"hw.limit_type":"high.degraded"});$t)
  ]}]}]}')
only_control=$(jq -c '.resourceMetrics[].scopeMetrics[].metrics |= .[:1]' <<< "$samples")
check() { jq -es --arg mode "$1" -f check.jq; }
reject() {
  if check "$1" <<< "$2" 2>/dev/null; then
    echo "Unexpected acceptance: $3" >&2
    exit 1
  fi
}
check full <<< "$samples"
check restored <<< "$samples"
check class-only <<< "$only_control"
reject class-only "" "empty export"
reject full "$only_control" "missing sensor"
reject class-only "$samples" "hardware leaked into partial mount"
reject class-only "$(head -n 2 <<< "$only_control")" "insufficient control samples"
reject full "$(jq -c '.resourceMetrics[].scopeMetrics[].metrics |= .[1:]' <<< "$samples")" "missing control"
reject full "$(jq -c '.resourceMetrics[].scopeMetrics[].metrics[1].gauge.dataPoints |= . + .' <<< "$samples")" "duplicate sensor"
reject restored "$(jq -c '.resourceMetrics[].scopeMetrics[].metrics[2].gauge.dataPoints[0].asDouble = 99' <<< "$samples")" "wrong limit"
reject full "$(jq -c '.resourceMetrics[].scopeMetrics[].metrics[1].gauge.dataPoints[0].attributes[0].value.stringValue = "other"' <<< "$samples")" "wrong chip"
reject class-only "$(jq -c '.resourceMetrics[].scopeMetrics[].metrics[0].gauge.dataPoints[0].timeUnixNano = "1000000000"' <<< "$only_control")" "replayed scrape"
