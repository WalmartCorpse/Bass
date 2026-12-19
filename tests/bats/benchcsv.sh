#!/usr/bin/env bash
# benchcsv.sh <slow ms> [<fast frames>] (bench.bats): print a MangoHud log:
# <fast frames> (default 11800) at 5 ms, then 200 frames at <slow ms>, so
# with 12000 frames the 1% low is 1000/<slow ms>.
echo "os,cpu,gpu,ram,kernel,driver,cpuscheduler"
echo "Bass,5700X,4070,32,7.3,595,lavd"
echo "fps,frametime,cpu_load,gpu_load"
awk -v slow="$1" -v n="${2:-11800}" 'BEGIN {
  for (i = 0; i < n; i++) print "200,5.000000,50,90"
  for (i = 0; i < 200; i++) printf "%.1f,%s,50,90\n", 1000 / slow, slow
}'
