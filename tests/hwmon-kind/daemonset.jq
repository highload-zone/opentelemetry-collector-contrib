(if $mode == "class-only" then "/sys/class/hwmon"
 elif $mode == "full" or $mode == "restored" then "/sys"
 else error("Unknown mount mode") end) as $path |
{name:"fixture", mountPath:("/hostfs"+$path), readOnly:true} as $mount |
{scenario:$mode} as $labels |
{
  apiVersion:"apps/v1", kind:"DaemonSet",
  metadata:{name:$mode},
  spec:{
    selector:{matchLabels:$labels},
    template:{
      metadata:{labels:$labels},
      spec:{
        automountServiceAccountToken:false,
        tolerations:[{key:"node-role.kubernetes.io/control-plane",operator:"Exists",effect:"NoSchedule"}],
        securityContext:{fsGroup:10001},
        volumes:[
          {name:"fixture",hostPath:{path:($root+$path),type:"Directory"}},
          {name:"config",configMap:{name:"config"}},
          {name:"results",emptyDir:{}}
        ],
        initContainers:[{
          name:"check",image:"busybox:1.37.0",
          volumeMounts:[$mount],
          command:["sh","-eu","-c",
            "p=/hostfs/sys/class/hwmon/hwmon0; test -L \"$p\"; readlink \"$p\"; " +
            (if $mode == "class-only" then "test ! -e \"$p\" && test ! -e /hostfs/sys/devices"
             else "test \"$(cat \"$p/temp1_input\")\" = 45000 && test \"$(cat \"$p/temp1_max\")\" = 100000" end)]
        }],
        containers:[
          {
            name:"collector",image:"otel/opentelemetry-collector-contrib:0.166.0",
            args:["--config=/config/collector.yaml"],
            env:[{name:"HOST_PROC",value:"/proc"}],
            volumeMounts:[$mount,{name:"config",mountPath:"/config",readOnly:true},{name:"results",mountPath:"/results"}]
          },
          {
            name:"observer",image:"busybox:1.37.0",command:["sleep","3600"],
            volumeMounts:[{name:"results",mountPath:"/results",readOnly:true}]
          }
        ]
      }
    }
  }
}
