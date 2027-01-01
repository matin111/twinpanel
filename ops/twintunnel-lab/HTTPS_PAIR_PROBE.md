# Bounded HTTPS path probe

This is an opt-in diagnostic, not a VPN, relay, or production transport. It echoes only authenticated synthetic POST bodies of at most 256 KiB. The origin listener binds only to loopback. Use a dedicated authorized HTTPS virtual host or explicitly approved exact-match location on an existing host. Confirm the reverse proxy/provider permits the test; never route subscriber traffic through this diagnostic. Never disable TLS verification. Never put the token in GitHub, chat, shell arguments, or public logs.

1. On the origin, run `python3 https_pair_probe.py keygen` (creates root-only token, refuses overwrite).
2. Securely copy the token file to the authorized test client, mode 0600. Use trusted SSH/SCP, verify host identities.
3. Start the origin for a limited window, e.g. `systemd-run --unit=tp-https-probe --property=RuntimeMaxSec=600 /usr/bin/python3 /root/https_pair_probe.py serve`.
4. After checking the actual active Nginx vhost, an operator may add the following exact-match location inside the intended HTTPS virtual host. Back up the config, run nginx -t before reload and restore it after the test. No automated edits to live configuration.

```nginx
location = /__tp_https_lab_v1 {
    client_max_body_size 256k;
    proxy_pass http://127.0.0.1:37986;
    proxy_http_version 1.1;
    proxy_set_header Authorization $http_authorization;
    proxy_cache off;
    proxy_read_timeout 15s;
    proxy_send_timeout 15s;
    access_log off;
    add_header Cache-Control "no-store" always;
}
```

5. On the authorized client: `python3 https_pair_probe.py probe https://YOUR_DOMAIN/__tp_https_lab_v1`. Success requires exact byte-for-byte echo and response digest, not merely HTTP 200. No redirects or invalid TLS.
6. Remove the exact-match location, validate and reload Nginx, stop the transient unit, remove token files from both hosts and temporary copies. No service is enabled at boot. No firewall changes, forwarding, routing, or production transport selection. Provider restrictions and sustained throughput are not established by this test.

## Per-node adaptive diagnostic

Run `python3 https_pair_probe.py adaptive https://YOUR_DOMAIN/__tp_https_lab_v1` on an authorized Iran node while the existing lab endpoint is active. The client generates 256 KiB of synthetic random bytes locally, verifies each echo, and prints a NODE_RESULT JSON summary (hostname, verified bytes, attempts, retries, elapsed time and payload rate). It starts at 16 KiB, reduces the attempted size on transient failure, and grows only after repeated successful exchanges. Stops on integrity, authentication or policy error. This measures a bounded test workload, not production capacity or a functioning VPN. The existing loopback echo server is single-threaded; do not infer aggregate scaling from single-node tests. Compare nodes separately first; shared origin, CDN and egress capacity can cap aggregate performance. For a future deployment, keep per-node credentials and assign complete sessions to healthy nodes, rather than striping an active session across unrelated hosts. Do not copy one lab token to a fleet or route production traffic to this diagnostic. Remove the temporary location and token after the approved test.

## Directional diagnosis

Update both lab server and client to this revision. Restart only the existing transient probe with the same lab token and bounded runtime. First run `python3 https_pair_probe.py directional http://127.0.0.1:37986/__tp_https_lab_v1` on origin; then `python3 https_pair_probe.py directional https://YOUR_DOMAIN/__tp_https_lab_v1` on the authorized client. Upload returns only a 32-byte digest; download requests a small size string and returns synthetic random bytes. Each direction has three bounded samples. Origin time excludes proxy buffering and network transit, so it is not end-to-end server latency. Compare both reports before attributing a bottleneck. This does not measure production capacity or implement a tunnel. Clean up after testing.
