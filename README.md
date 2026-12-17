# rescue-lab: Linux web server recovery lab

A small Python web server run as a systemd service on Ubuntu (WSL2), broken on purpose in three ways and recovered using evidence instead of guesswork.

## Architecture

```mermaid
flowchart LR
    client([curl / healthcheck.sh]) -->|":8080"| svc
    subgraph host["Ubuntu (WSL2)"]
        systemd[["systemd<br/>Restart=on-failure, RestartSec=3"]] -->|starts and supervises| svc["rescue-lab service<br/>Python web server<br/>runs as user rescue"]
        svc -->|reads| www[("/opt/rescue-lab/www")]
        svc -->|stdout / stderr| journal[(journald)]
    end
```

The three faults hit three different layers: **the process** (stopped), **file permissions** (unreadable web root) and **the network port** (taken by another process). Each one looks different to `healthcheck.sh`, `systemctl`, `journalctl` and `ss`, as the table below shows.

## Contents

| File | Purpose |
|---|---|
| `healthcheck.sh` | Checks service, port and HTTP. Exits `0` if healthy, `1` if any check fails |
| `runbook.md` | One-page incident runbook with decision table and fixes |
| `evidence/` | Screenshots of each drill (symptom, proof of cause, recovery) |

Service: `rescue-lab` on port 8080, runs as user `rescue`, serves `/opt/rescue-lab/www`.
Unit file: `/etc/systemd/system/rescue-lab.service` (`Restart=on-failure`, `RestartSec=3`).

## Day-to-day commands

**Logs**
```bash
systemctl status rescue-lab --no-pager
sudo journalctl -u rescue-lab -n 20 --no-pager
sudo journalctl -u rescue-lab --since "10 min ago" --no-pager
```

**Port inspection**
```bash
sudo ss -tlnp | grep 8080 # who is listening, with PID
systemctl show -p MainPID rescue-lab # the service's own PID
```
If the two PIDs differ, something else owns the port.

**Verification**
```bash
./healthcheck.sh; echo "exit: $?" # three [OK], exit 0
curl -s -o /dev/null -w "%{http_code}\n" localhost:8080   # 200
sudo -u rescue cat /opt/rescue-lab/www/index.html # works as the service user
```

## The three failure cases

| # | Observation | Cause | Command that proved it | Fix |
|---|---|---|---|---|
| 1 | `Connection refused`; health check: all three FAIL, exit 1 | Service stopped (`signal=TERM`, clean stop, not a crash) | `systemctl status rescue-lab` showed `inactive (dead)` | `sudo systemctl start rescue-lab` |
| 2 | Service active, port listening, but HTTP 404 | Web root owned by root with mode 700, so user `rescue` could not read it | `sudo -u rescue ls /opt/rescue-lab/www` gave `Permission denied`; journal: `No permission to list directory` | `sudo chown -R rescue: /opt/rescue-lab/www` and `sudo chmod 755 /opt/rescue-lab/www` |
| 3 | Service `failed`, `status=1/FAILURE`; port still answers 200 | Another process (PID 1155) already held port 8080 | Journal: `OSError: [Errno 98] Address already in use`; `sudo ss -tlnp` showed PID 1155, not the service's PID 1164 | `kill` the rogue process, start the service, confirm `MainPID` equals the `ss` PID |

Recovery of each was verified with `./healthcheck.sh` returning three `[OK]` and `exit: 0`.

### Self-healing test
After setting `Restart=on-failure`, the process was killed with `kill -9`. systemd restarted it within seconds (PID 1322 became 1341) and the health check passed. A manual `systemctl stop` does not trigger a restart.

## Evidence

| | |
|---|---|
| **1. Service stopped** ![service stopped](evidence/service_stopped.png) | **2. Permission fault** ![permissions](evidence/permissions.png) |
| **3. Port conflict** ![port conflict](evidence/port-conflict.png) | **Self-healing: `kill -9`, then systemd restarts it** ![restart test](evidence/restart_test.png) |

The full incident runbook, with a triage table, fixes and escalation rules, is in [runbook.md](runbook.md).

## Lessons

- A 404 can hide a permission problem.
- A 200 does not prove the right process is serving. Compare PIDs.
- A health check run immediately after `systemctl start` can false-fail because the port is not bound yet. Wait a moment and re-run.

## Cleanup

```bash
jobs                                   # check for leftover background jobs
sudo ss -tlnp | grep 8080              # find any stray listener, then kill <PID>
sudo systemctl disable --now rescue-lab
sudo rm /etc/systemd/system/rescue-lab.service
sudo systemctl daemon-reload
sudo rm -rf /opt/rescue-lab
sudo userdel rescue
rm -rf ~/rescue-lab                    # only if you no longer need the project files
```
