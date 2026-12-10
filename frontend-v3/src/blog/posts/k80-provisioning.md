---
title: Provisioning the K80: a 2014 datacentre card goes to work
date: 2026-11-13
category: Hardware
excerpt: A $211 CAD datacentre card with no fans, no video outputs and a dead architecture can still be made useful, if you understand why it was cheap.
---

![The K80 as it arrived: stock shroud, no fans, no video outputs](/blog/k80-provisioning/original_card.jpg)

This machine is called the K80 server. It gets its name from a 2014
Nvidia datacentre GPU I bought in July of 2023 after doing some research
on options for cheap compute. After watching [this YouTube video](https://www.youtube.com/watch?v=zh4SnZET93Q&t=2s)

It can run some large language models through llama.cpp compiled from
source. Because of the older hardware they are quite slow, so it is not
the ideal machine for anything interactive. Long research tasks are
where it still works.

- 24GB GPU = $125
- Connector cable = $35
- 3 X 120mm fans = $45
- Zip Ties = $6

**Total: $211 CAD.**

## Why the card is cheap

A K80 costs a fraction of a consumer card with 24GB. But there is no
such thing as a free lunch.

Pros
- It architecture is outdated
- draws 300 watts with no fans of its own
- the cards native cooling uses fans designed for datacenters, too noisy
  to run in a homelab.
- It has no video outputs
- the 24GB of memory is split across 2 dies

Cons
- effective on dynamic range problems - double precision, FP64 pipeline
- the 24GB of memory is split across 2 dies (yes this is a pro and a con)

Old hardware does not just run slower. It locks the software stack. CUDA
11.4 is the ceiling. PyTorch 1.13.1 is the last release that shipped
kernels for this architecture. PyTorch 2.x will happily see the card and
then fail on every operation.

## The mod

![Before: stock shroud, passive](/blog/k80-provisioning/original_card_2.jpg)

![After: shroud off, 3x 120mm fans](/blog/k80-provisioning/modded_k80.jpg)

The stock shroud came off and three 120 mm fans went onto the heatsinks,
zip-tied in place. The original screw posts are preserved and act as
standoffs and alignment anchors. But the retention is the zip ties. I am
saying that up front because the photos show it immediately. This is not
a rigid structural mount. It is a deliberate, cheap, reversible hack. It
has held for three years.

## The BIOS flash

The card needed a board firmware update to be reliable. The board has a
Flash BIOS Button. You put the firmware on a USB stick and press the
button. The embedded controller flashes the chip without a CPU or GPU
involved. Told plainly, the procedure is simple. Format a stick FAT32,
drop the new firmware on it, power the system fully off, press the
button once, and watch the LED. What the LED does tells you everything.
It blinks for three to eight minutes and then goes dark on success. A
solid red light that never blinks means the file was rejected and
nothing was written. That little table cost me two days to learn. The
next section is why.

## The no-POST

After the flash succeeded, the board would not POST at all. Then it got
worse. Seven hurdles, all of which presented as "the flash failed", and
none of which was.

A solid LED is a rejection, not a failure. Zero bytes were written and
the old firmware was intact. The fix was the stick, not the chip.
Flashback only runs at full power-off. Two attempts were wasted pressing
the button while the board was running. A 28.9 GB stick is too big. The
same stick worked first try once the FAT32 partition was cut to 2 GB.
After the flash, the board still would not POST. The fix was clearing
the CMOS and reinstalling the RAM sticks in a particular order (the
order matters, see the recovery notes).

Then enable Above 4G Decoding in the BIOS. A CMOS clear resets it to
Disabled. The K80's 24 GB of VRAM cannot be mapped below the 4 GB
boundary.

![Where the setting lives: Advanced \ PCI Subsystem Settings](/blog/k80-provisioning/above_4g_memory_in_bios_settings.jpg)

![The money shot: Above 4G memory / Crypto Currency mining = Enabled](/blog/k80-provisioning/above_4G_memory_enabled.jpg)

## Memory tuning

A CMOS clear also drops the memory to its SPD default. That is roughly
27 percent less bandwidth than the machine was running. The normal fix
on this board is the XMP profile, one click and done. I could not use
it. The population is mixed. One pair of sticks is 32 GB and the other
is 16. The two sets carry different timings, so a single XMP profile
does not describe both. The fix was my own timings instead. 2933 with
CL16 at 1.3250 volts, tuned by hand.

![BIOS memory overclocking settings](/blog/k80-provisioning/bios_memory_overclocking_settings.jpg)

## Memory and stability tests

After tuning the memory I decided to run a quick memtest with
Memtest86+. It froze at one second. The version (5.01) of Memtest86+
was the cause of that freezing bug. So I used the stress test instead.

## First boot

Once we booted into the OS, I ran `nvidia-smi` and both dies showed up.
Both POST, both visible, and idle temperatures sit around 35C with the
fans at their quietest.

![Both K80 dies visible to the OS](/blog/k80-provisioning/k80_cards_available.png)

Then I stress tested the tuned memory with stressapptest.

    sudo stressapptest -m 42576 -s 500

The -m flag is the amount of memory to test in MB, about 42 of the 48
installed. The -s flag is the duration in seconds, so 500 runs the test
for a little over eight minutes.

![Stress test results on the tuned memory](/blog/k80-provisioning/stressapptest_results.jpg)

## Thermal baseline: the die-delta

I ran into the same overheating challenge the video describes, once
both dies were under full load at the same time. Die 0 runs hotter than
die 1, and the gap grows the longer the load holds. My day-to-day answer
is practical. I usually run one die at a time, or I set a power cap on
each die and let the card throttle. The workloads I run are not
micro-calculations. They are jobs whose results are unaffected when a
throttling cap slows the clocks down. The trick with hardware like this
is to find the workloads that suit it, the ones that align with what the
card is actually good at, instead of fighting its thermal limits.

The follow-up post, where this card earns its place against cloud
pricing, is next.
