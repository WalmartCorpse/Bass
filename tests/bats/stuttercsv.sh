#!/usr/bin/env bash
# stuttercsv.sh <seconds> [<at_s>:<ms>]... (detective.bats, bench.bats): print
# a MangoHud log with the elapsed column (ns since the log's start), as
# MangoHud writes it: 5 ms frames for <seconds>, plus one <ms> frame that
# ends at <at_s> seconds for each spike given (spikes in time order).
echo "os,cpu,gpu,ram,kernel,driver,cpuscheduler"
echo "Bass,5700X,4070,32,7.3,595,lavd"
echo "fps,frametime,cpu_load,gpu_load,elapsed"
secs="$1"
shift
awk -v secs="$secs" -v spikes="$*" 'function frame(ms) {
    t += ms
    printf "%.1f,%.6f,50,90,%d\n", 1000 / ms, ms, t * 1000000
  }
  BEGIN {
    n = split(spikes, sp, " ")
    t = 0
    for (i = 1; i <= n; i++) {
      split(sp[i], p, ":")
      at = p[1] * 1000
      ms = p[2] + 0
      while (t + 5 <= at - ms) frame(5)
      if (at - ms - t > 0.0005) frame(at - ms - t)
      frame(ms)
    }
    while (t < secs * 1000) frame(5)
  }'
