### State overview

```
NORMAL (0)
  ↓ power loss detected
OUTAGE_TIMER (1)
  ↓ grace expired or runtime threshold reached
GRACEFUL (2)
  ↓ runtime critical or LOWBATT
FORCE (3)
  ↓ runtime critical
HOST (4)
  ↓ shutdown initiated
TERMINAL (5)
```

---

### State definitions

#### NORMAL (stage 0)

Default operating state.

Conditions:

- UPS status OL (On Line)

Behavior:

- No action
- Continuous UPS monitoring

Transitions:

```
OB detected → OUTAGE_TIMER
LB detected → OUTAGE_TIMER
```

---

#### OUTAGE_TIMER (stage 1)

Power loss detected. Waiting before shutdown to avoid unnecessary VM disruption from short outages.

Behavior:

- Record outage start time
- Monitor runtime
- Monitor outage duration

Transitions:

```
OL restored → NORMAL

runtime < GRACE_RUNTIME → GRACEFUL
elapsed > GRACE_DELAY → GRACEFUL

runtime < FORCE_RUNTIME → FORCE
LB detected → FORCE

runtime < HOST_RUNTIME → HOST
```

---

#### GRACEFUL (stage 2)

Ordered shutdown phase designed to minimize infrastructure disruption.

Behavior:

###### Initial actions

- Snapshot running VMs
- Load dependency configuration
- Start shutdown scheduler

###### Shutdown order

1 DEP_VMS (dependent systems)
2 NON_DEP_VMS (infrastructure systems)

###### Execution model

DEP_VMS:

```
Cycle 1:
Send graceful shutdown

Cycle N:
Force remaining DEP VMs
```

NON_DEP_VMS:

```
Every NON_DEP_INTERVAL cycles:

Verify previous VM stopped
Force if necessary

Shutdown next VM
```

Transitions:

```
OL restored → NORMAL

runtime < FORCE_RUNTIME → FORCE
LB detected → FORCE

runtime < HOST_RUNTIME → HOST
```

---

#### FORCE (stage 3)

Emergency cleanup stage prioritizing battery preservation.

Behavior:

###### First cycle

Force stop DEP_VMS.

###### Second cycle

Force stop all remaining running VMs.

Purpose:

Ensure no VM remains running when runtime becomes critical.

Transitions:

```
OL restored → NORMAL

runtime < HOST_RUNTIME → HOST
```

---

### HOST (stage 4)

Final shutdown preparation.

Behavior:

- Snapshot remaining VMs
- Force stop any remaining VMs
- Flush disk buffers
- Shutdown host

Execution sequence:

```
Force remaining VMs
Short delay
sync filesystem
shutdown host
```

Transitions:

```
Host shutdown → TERMINAL
```

---

#### TERMINAL (stage 5)

Final state before process exit.

Behavior:

- No further actions
- Process exits cleanly

Purpose:

Prevent service restart loops.

---

### Transition rules

#### Monotonic stage progression

Stages never downgrade automatically:

```
NORMAL → OUTAGE → GRACEFUL → FORCE → HOST → TERMINAL
```

Exception:

```
Any stage → NORMAL (if power restored)
```

This ensures predictable behavior and prevents oscillation.

---

### UPS status interpretation

nutcracker evaluates:

```
OL → On Line
OB → On Battery
LB → Low Battery
```

Important policy:

```
UPS communication loss alone never triggers shutdown.
```

Behavior on communication failure:

```
Short failures → ignored
Medium failures → logged
Long failures → warning logged

Shutdown logic continues based on last known values.
```

Purpose:

Prevent unnecessary shutdown from transient USB or NUT failures.

---

### Timing model

Controller loop:

```
Default loop interval: 2 seconds
```

Graceful timing example:

```
0s  enter GRACEFUL
2s  DEP shutdown
10s DEP force
16s NON_DEP start
+10s next NON_DEP
```

Exact timing depends on configuration.

---

### Persistence model

State is stored in:

```
/run/nut/nutcracker.state
```

Stored values:

```
current stage
outage start time
running VM snapshot
graceful scheduler progress
force progress
```

Purpose:

Allow safe recovery after service restart.

Example:

```
Service restarts during GRACEFUL:
Scheduler resumes from last known VM.
```

---

### Failure handling strategy

nutcracker is designed to tolerate:

- Service restart
- UPS read failures
- VM shutdown delays
- Unexpected VM termination

Key strategies:

- Idempotent operations
- Persistent scheduler state
- Monotonic transitions
- Conservative escalation

---

### Design rationale

Key design decisions:

#### Why staged shutdown?

Prevents unnecessary VM disruption during short outages.

#### Why runtime-based decisions?

UPS runtime estimates vary with load. Runtime thresholds allow safer escalation.

#### Why dependency ordering?

Prevents infrastructure collapse during shutdown.

Example:

```
Stopping storage before application VMs risks corruption.
```

#### Why persistent state?

Ensures safe behavior if controller restarts mid-shutdown.

#### Why not use NUT LOWBATT hook?

LOWBATT provides only a single shutdown trigger. Continuous evaluation allows safer staged shutdown.

---

### Summary

nutcracker implements a deterministic shutdown controller focused on:

- Predictable behavior
- Infrastructure safety
- Minimal disruption
- Recovery safety

The goal is not fast shutdown, but correct shutdown.
