# Each OTLP request must contain a live control from the same scrape.
def points($name):
  [.resourceMetrics[].scopeMetrics[].metrics[] | select(.name == $name)
   | .unit as $unit | .gauge.dataPoints[]
   | {unit: $unit, value: .asDouble, time: .timeUnixNano,
      attrs: [.attributes[]? | {key, value: .value.stringValue}] | sort_by(.key)}];

def reading($value; $extra):
  {unit: "Cel", value: $value, attrs: ([
    {key:"hw.id", value:"coretemp_hwmon0_temp1"},
    {key:"hw.name", value:"coretemp"},
    {key:"hw.parent", value:"coretemp_hwmon0"},
    {key:"hw.sensor_location", value:"temp1"}
  ] + $extra | sort_by(.key))};

def check:
  points("system.uptime") as $control |
  points("hw.temperature") as $temps |
  points("hw.temperature.limit") as $limits |
  if ($control | length) != 1 or ($control[0].value | type) != "number"
     or $control[0].value <= 0 or ($control[0].time | tostring | test("^[1-9][0-9]+$") | not)
  then error("Missing or invalid uptime control")
  elif $mode == "class-only" then
    if ($temps + $limits | length) != 0 then error("Unexpected hardware data through a dangling link") else . end
  elif $mode == "full" or $mode == "restored" then
    if ($temps | map(del(.time))) != [reading(45; [])] or
       ($limits | map(del(.time))) != [reading(100; [{key:"hw.limit_type", value:"high.degraded"}])]
    then error("Unexpected temperature, limit, point count or sensor identity") else . end
  else error("Unknown mount mode") end |
  $control[0].time;

map(check) as $times |
if ($times | length) < 3 or ($times | unique | length) != ($times | length)
then error("Expected at least three distinct scrape timestamps without duplicates")
else {mode: $mode, scrapes: ($times | length)} end
