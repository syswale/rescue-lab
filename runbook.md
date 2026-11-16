# Runbook: rescue-lab web service

**Service:** `rescue-lab` (systemd) · **Port:** 8080 · **Runs as:** `rescue` · **Web root:** `/opt/rescue-lab/www` · **Health check:** `~/rescue-lab/healthcheck.sh`

## 1. Triage

```bash
cd ~/rescue-lab && ./healthcheck.sh; echo "exit: $?"
```


| service | port 8080 | HTTP | Likely cause | Go to |
|---|---|---|---|---|
| FAIL | FAIL | 000 | Service stopped | A |
| OK | OK | 404 / 403 | Permission problem | B |
| FAIL (failed) | OK | 200 | Port conflict (another process answers) | C |
| OK | FAIL | 000, just after a start | Race: port not bound yet. Wait 2s, re-run | - |

Always confirm with `systemctl status rescue-lab --no-pager` before fixing anything.

## A. Service stopped

- **Symptom:** `curl` says `Connection refused`; status shows `inactive (dead)`.
- **Diagnose:** `systemctl status rescue-lab --no-pager` and `sudo journalctl -u rescue-lab -n 20 --no-pager`
- **Rule out a crash:** `code=killed, signal=TERM` plus `Deactivated successfully` means a clean stop. `code=exited` with a non-zero status or a traceback means a crash: read the journal before restarting.
- **Fix:** `sudo systemctl start rescue-lab`
- **Verify:** health check shows three `[OK]`, `exit: 0`.

## B. Permission problem

- **Symptom:** service active, port listening, but HTTP 404. Journal says `No permission to list directory`.
- **Diagnose (reproduce it as the service user):**
  ```bash
  sudo -u rescue ls /opt/rescue-lab/www       # Permission denied = confirmed
  namei -l /opt/rescue-lab/www/index.html     # find the directory that blocks access
  stat -c '%U:%G %a' /opt/rescue-lab/www
  ```
- **Fix:**
  ```bash
  sudo chown -R rescue: /opt/rescue-lab/www
  sudo chmod 755 /opt/rescue-lab/www
  ```
- **Verify:** `sudo -u rescue cat /opt/rescue-lab/www/index.html` works, then health check `exit: 0`.

## C. Port conflict

- **Symptom:** `systemctl status` shows `failed (Result: exit-code)`; journal shows `OSError: [Errno 98] Address already in use`.
- **Diagnose:**
  ```bash
  sudo ss -tlnp | grep 8080  # who holds the port, with PID
  systemctl show -p MainPID rescue-lab # the service's own PID
  ```
  If the PIDs differ, another process owns the port.
- **Warning:** the health check can show port OK and HTTP 200 here, because the other process answers. A 200 does not prove the right process is serving.
- **Fix:** identify the owner first (`ps -fp <PID>`). If it is safe to stop: `sudo kill <PID>`. Otherwise move the service to another port. Then `sudo systemctl start rescue-lab`.
- **Verify:** health check `exit: 0` **and** `MainPID` equals the PID shown by `ss`.

## Escalation

Escalate to the service owner if:
- the fix has not restored service within 15 minutes;
- the process holding the port is unknown or not yours to stop;
- the service fails again right after a clean restart;
- the journal shows an error not covered above.

## Post-incident

1. Log the timeline: first symptom, detection, cause, fix, recovery time.
2. Record the exact command that proved the cause, and what it ruled out.
3. Keep the evidence (command output or screenshots) in `evidence/`.
4. Prevention in place: `Restart=on-failure` and `RestartSec=3` in the unit file. Tested by killing the process (PID 1322); systemd brought it back as PID 1341. A manual `systemctl stop` does not auto-restart, by design.
5. Recommended: add a retry loop to `healthcheck.sh` so a check right after a start does not false-fail.

## Lessons

- A 404 can hide a permission problem. Check `sudo -u <service-user> ls <webroot>` and the journal.
- A 200 does not prove the right process is answering. Compare PIDs.
- Prove the fault exists before running the fix, and run only one step at a time.
