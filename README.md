### nutcracker

A deterministic UPS-aware shutdown orchestrator for Proxmox environments.

nutcracker is a small systemd daemon that continuously evaluates UPS state via NUT and performs staged, dependency-aware VM shutdown when power loss occurs. Unlike traditional LOWBATT triggers, nutcracker makes runtime-aware decisions and executes a controlled drain sequence to minimize infrastructure disruption.

The project focuses on predictable behavior, restart safety, and operational reliability rather than simple shutdown automation.

---

### Version

Current version: 1.0.0

---

### Features

• Deterministic shutdown state machine
• Dependency-aware VM shutdown ordering
• Graceful → force escalation logic
• UPS runtime-based decision making
• Persistent state recovery after restart
• Restart-safe execution model
• UPS communication failure tolerance
• Minimal runtime footprint
• systemd-native operation

---

### Architecture

nutcracker operates as a simple deterministic state machine:

```
NORMAL
  ↓
OUTAGE TIMER
  ↓
GRACEFUL (ordered VM shutdown)
  ↓
FORCE (cleanup remaining VMs)
  ↓
HOST (final cleanup + shutdown)
```

---

### State overview

**NORMAL** System operating normally.

**OUTAGE TIMER** Power loss detected. Waiting grace delay to avoid unnecessary shutdown from short outages.

**GRACEFUL** Ordered VM shutdown:

- Dependent VMs first
- Infrastructure VMs last
- Progressive shutdown queue

**FORCE** Remaining VMs forcibly stopped to preserve battery margin.

**HOST** Final VM sweep and host shutdown.

---

### Design principles

nutcracker was designed around reliability and predictable behavior:

- Deterministic state transitions
- No duplicate shutdown requests
- Restart-safe operation
- Battery-aware decisions
- Dependency-aware VM ordering
- Minimal external dependencies
- Fail-safe behavior on UPS communication loss

---

### Requirements

Required:

- Proxmox VE or Debian-based Linux
- Network UPS Tools (NUT) installed and configured
- systemd
- Root privileges

Recommended:

- NUT polling interval ≤ 2 seconds
- QEMU guest agent installed in VMs
- Proper VM dependency mapping

---

### Setup

Clone repository:

```bash
git clone https://github.com/world-wide-dev/nutcracker.git

cd nutcracker
```

Install:

```bash
child +x ./install.sh
sudo ./install.sh
```

Enable service:

```bash
systemctl enable nutcracker
systemctl start nutcracker
```

Check status:

```bash
systemctl status nutcracker
journalctl -t nutcracker -f
```

---

### Configuration

nutcracker reads VM shutdown ordering from:

```bash
/etc/nut/nutcracker.conf
```

Example:

```bash
DEP_VMS="101 102"
NON_DEP_VMS="103 104"
```

###### DEP_VMS

VMs depending on other services. Shut down first.

Examples: • Application servers • Frontend services • Workers

###### NON_DEP_VMS

Infrastructure VMs that other systems depend on. Shut down last.

Examples: • Storage • Databases • Authentication services • Network services

If configuration is empty, nutcracker shuts down all running VMs.

---

### Operation model

nutcracker continuously polls UPS state using:

```bash
upsc ups@localhost
```

Decisions are based on:

• UPS status (OL / OB / LB) • Remaining runtime • Outage duration • VM shutdown progress

Unlike standard NUT shutdown handling, nutcracker does not rely on LOWBATT triggers. Instead it continuously evaluates system state to allow staged shutdown decisions.

---

### Tested scenarios

Tested against:

• Short outages (<30 seconds) • Multi-minute outages • Runtime threshold transitions • UPS communication loss • Service restart during shutdown • VM dependency ordering

Hardware tested:

```
APC BX950MI-FR UPS
```

---

### Tested hardware

Tested with:

APC BX950MI-FR UPS

---

### Notes

nutcracker intentionally runs as a standalone daemon rather than relying on NUT event hooks. This allows:

• Continuous state evaluation
• Runtime-based decisions
• Controlled escalation
• Safer recovery behavior

Requires root privileges for VM and system operations.

AI-assisted development tools (ChatGPT) were used for architecture discussion and troubleshooting. All implementation decisions and integration testing were reviewed during development.

---

### Repository structure

```
nutcracker/
├── nutcracker.sh
├── nutcracker.conf.example
├── install.sh
├── uninstall.sh
├── systemd/
│   └── nutcracker.service
├── docs/
│   ├── design.md
│   └── state-machine.md
├── README.md
└── LICENSE
```

---

### Status

Personal infrastructure project, currently stable for single-node Proxmox environments.

Version 1 focuses on deterministic shutdown behavior.

---

### Possible future improvements

###### v1 polish

• Stage duration logging
• VM shutdown timing metrics
• Outage duration reporting

###### v2 ideas

• Online power debounce logic
• Automatic VM restart after recovery
• Outage statistics tracking
• Battery health tracking
• Multi-node coordination

---

### License

MIT License – see LICENSE file for details.

Copyright © 2026 Peter Karpati (world-wide-dev)
