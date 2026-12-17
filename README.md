# Windows Fleet Health Reporter

A small, free, **read-only** PowerShell utility that prints a quick health
snapshot of a Windows PC and saves it as JSON — handy when you manage a
fleet of Windows machines and want a fast, scriptable "is this PC okay?"
check without installing anything.

> **Transparency:** This utility is maintained by
> [OniConnect](https://oniconnectrmm.com), a remote monitoring and
> management (RMM) platform for IT teams. The tool is fully standalone:
> it needs no OniConnect account, contains no tracking, and sends no data
> anywhere. If you later want continuous monitoring, alerts, and
> admin-approved repairs across many PCs, that's what OniConnect does —
> but this script is useful entirely on its own.

## What it reports

- Operating system, version/build, architecture, manufacturer/model, memory
- Uptime and last boot time
- Fixed-disk size and free space (warns under 15% free)
- Pending-reboot indicators (Component Based Servicing, Windows Update,
  pending file renames)
- Windows Update last successful check / install times and service state
- Microsoft Defender status: antivirus on/off, real-time protection,
  tamper protection, signature freshness, last quick/full scan
- Automatic-start services that are currently stopped (top 20, with total
  count — note some are trigger-started and idle by design)

Output is a readable console summary plus a structured JSON file
(`fleet-health-report.json` by default) you can collect, diff, or feed
into your own tooling.

## Safety: read-only, no network

- **Read-only.** The script only reads CIM/WMI data, service state, and a
  few registry values. It changes no settings, starts/stops no services,
  and installs nothing.
- **No data leaves the machine.** There are no network calls, no uploads,
  no telemetry. The only file written is the local JSON report you asked
  for (skip it with `-NoFile`).
- **No admin required.** It runs as a normal user; on locked-down
  machines a few fields may simply come back empty.
- The full source is one short file — read it before you run it. That's
  the point.

## Usage

Requires Windows PowerShell 5.1 (built into Windows 10/11) or PowerShell 7+.

```powershell
# Basic run: summary on screen + .\fleet-health-report.json
.\health-report.ps1

# Choose where the JSON goes
.\health-report.ps1 -OutputPath C:\Reports\pc01-health.json

# Console summary only, write no file
.\health-report.ps1 -NoFile

# Also return the report object for your own automation
$report = .\health-report.ps1 -NoFile -PassThru
$report.pending_reboot.any
```

If your execution policy blocks local scripts, run it for this one
invocation only (this changes nothing permanently):

```powershell
powershell -ExecutionPolicy Bypass -File .\health-report.ps1
```

### Example summary

```text
=== Windows Fleet Health Report ===
Computer      : DESKTOP-EXAMPLE
OS            : Microsoft Windows 11 Pro (build 26100, 64-bit)
Uptime        : 123.45 hours (last boot 2026-12-12T09:15:00.0000000+02:00)
Memory        : 15.79 GB
Disk C:       : 84.2 GB free of 237.5 GB (35.5% free)
Pending reboot: No
Windows Update: last successful check 2026-12-17 08:30:12
Defender      : antivirus on, real-time protection on, signatures updated 2026-12-17T07:00:00.0000000+02:00
Auto services stopped: 3 (listing 3; some may be trigger-started and idle by design)
  - ExampleService (Example Service)
JSON report written to: C:\Users\you\fleet-health-report.json
No data was sent anywhere. This report stayed on this computer.
```

## JSON structure

Top-level keys: `schema_version`, `generated_at`, `tool`,
`operating_system`, `disks[]`, `pending_reboot`, `windows_update`,
`defender`, and `stopped_auto_services` (`total`, `listed`, `items[]`).
Fields that could not be read are `null` rather than guessed.

## Limitations

- Windows only.
- Defender fields are empty when a third-party antivirus replaces
  Defender or the Defender module is unavailable — the report says so
  explicitly instead of guessing.
- "Stopped automatic services" includes trigger-started services that are
  legitimately idle; treat the list as "worth a look", not "broken".

## License

MIT — see [LICENSE](LICENSE). Use it, fork it, ship it in your own
toolkit.

---

Maintained by [OniConnect](https://oniconnectrmm.com) — Windows fleet
monitoring, alerts, and admin-approved one-click repairs for IT teams and
companies of all sizes.
