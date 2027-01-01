# Automatic overclocking: what it changes and why

`bass oc`, for the owner's Ryzen 7 5700X and RTX 4070. Goal: games. Checked 2026-12-31.

## What the sources say

| Change | Gain | Source | In `bass oc` |
| --- | --- | --- | --- |
| RTX 4070 core and memory offset | 4.8 to 7.3 % (one 3DMark scene, seven cards) | [TechPowerUp: Gainward](https://www.techpowerup.com/review/gainward-geforce-rtx-4070-ghost/41.html), [ASUS TUF](https://www.techpowerup.com/review/asus-geforce-rtx-4070-tuf/41.html) | yes |
| RTX 4070 at lower voltage | about stock speed at 190 W instead of 200 W | [TechPowerUp forum](https://www.techpowerup.com/forums/threads/rtx-4070-efficiency-undervolting.307388/) (one card) | the same thing: an offset means more MHz at each voltage |
| 5700X, much higher power limit | the 5800X (142 W instead of 76 W) is 1.9 % faster in games | [Tom's Hardware](https://tomshardware.com/reviews/amd-ryzen-7-5700x-cpu-review/3) | no: heat for nearly nothing |
| 5700X Curve Optimizer | no good game test found; higher clocks inside the same limit | - | yes: no extra power, less heat in a small case |
| +200 MHz boost override | one test says 5 % in games from 0.8 % more clock, which does not add up | [WindowsForum](https://windowsforum.com/news/amd-ryzen-curve-optimizer-guide-undervolt-boost-clocks-stability-testing-and-real-world-gains.446809/) | no: and two Linux tools disagree on what its command does |
| Locked-core unlock (nv-uefi-unlocker) | 4.3 % more cores, 1 to 2 % in an AI test | [Digialps](https://digialps.com/nv-uefi-unlocker-local-ai/) | no: days old, no game test, lost in sleep, needs Secure Boot off |
| Changed VBIOS for more watts | not measured | [Techtroduce](https://www.techtroduce.com/nvidia-vbios-tools-rtx-gpu-power-voltage-limits/) | no: can damage the card |
| RAM at XMP instead of the slow default | can beat any CPU change here | [Tom's Hardware](https://www.tomshardware.com/uk/features/ryzen-5000-ram-guide) | `bass hw check` says when it looks off |

## How it stays safe

- The setting on trial is on the disk before it is set. A freeze means: that one failed, go on with the next.
- Loads check their own answers; a wrong one counts as a failure long before a crash. Memory that gets slower instead of wrong (GDDR6X repairs errors) counts as failed too.
- Every result is taken back by a margin, then everything runs together for half an hour, with and without Bass Boost's clock lock.
- It stops at 88 °C (processor) and 86 °C (graphics card), and goes back to stock.
- A graphics overclock that is not at least 1 % faster in the Bass test is dropped.

## Commands to the CPU

`MP1 0x35` sets and `0x48` reads one core's offset, argument `core << 20 | offset & 0xFFFF`. The same in [ruv.py](https://github.com/svenlange2/Ryzen-5800x3d-linux-undervolting), [linux-corecycler](https://github.com/placeholderwastakentwice/linux-corecycler) and [zencurve](https://github.com/LeagueRaINi/zencurve). Only with all eight cores of one die working is Linux's core number surely the CPU's own, so other chips are refused. Every write is read back.

## Limits

- The loads are shorter than a week of games. That is why everyday use is watched too (`bass-oc down` and `boot`).
- No automatic test finds everything. Ray tracing is not tested.
- With Secure Boot on, the driver for the CPU part may not load (it is not signed). Then only the graphics card is tuned, and `bass oc status` says so.
