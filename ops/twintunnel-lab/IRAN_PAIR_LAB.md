# Isolated Iran pair test

Run this script locally on each node from a trusted console. No SSH from the mother, production tunnel install, forwarding, NAT, or default route modification. Existing lab interface, port, or overlapping routes cause refusal. Temporary pair-specific INPUT exceptions and a dedicated connected /30 route are removed on normal completion or catchable interruption. A power loss or SIGKILL may leave temporary resources; inspect before rerunning. FoU is unencrypted; only synthetic ping traffic is allowed in this lab, never customer data. AWG uses existing compatible binaries and separate locally generated keys. No package install is attempted. If a binary is missing, report the error rather than installing on production without review.

Example Iran ir7 and Netherlands exit, run exit then Iran in separate consoles within 30 seconds:

```bash
# exit
python3 iran_pair_lab.py run --mode fou --role exit --local 153.76.122.73 --remote 185.218.139.44
# Iran
python3 iran_pair_lab.py run --mode fou --role iran --local 185.218.139.44 --remote 153.76.122.73
```

Each host prints repeated 56 and 1100 byte ICMP round-trip loss. Only compare overlapping time windows. Require sustained low loss (target <= 1% in longer follow-up tests), stability and then TCP/UDP application throughput before any production change. A short ping test alone cannot establish one-way loss, capacity or readiness.

For AWG, first run `python3 iran_pair_lab.py keygen` on both hosts. Exchange the printed PUBLIC_KEY only, never private files. Then repeat the above commands with `--mode awg --peer-key OTHER_HOST_PUBLIC_KEY`. This intentionally uses only existing amneziawg-go and awg binaries; incompatible configuration fails closed. Keys are retained in a root-only lab directory for subsequent tests. No production transport selection or panel release change is made.
