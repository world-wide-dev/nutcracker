### Design notes

This document describes the design decisions and engineering considerations behind nutcracker.

The goal of the project was not simply to shut down a Proxmox host during power loss, but to do so in a predictable and infrastructure-safe way.

---

### Problem statement

Standard NUT shutdown workflows typically rely on a single LOWBATT trigger:

```
LOWBATT → shutdown host
```

This approach has several limitations:

- No control over VM shutdown order
- No reaction to short outages
- No dependency awareness
- No runtime-based decisions
- No recovery handling
- No staged escalation

In infrastructure environments this can cause:

- unnecessary downtime
- data corruption risk
- broken service dependencies
- wasted battery margin

nutcracker was designed to address these limitations.

---

### Design goals

Primary goals:

- Deterministic behavior
- Infrastructure-safe shutdown ordering
- Runtime-aware escalation
- Restart-safe operation
- Minimal system overhead
- Predictable failure handling

Secondary goals:

- Simple deployment
- Minimal dependencies
- Easy configuration
- Transparent operation

Non-goals:

- High availability coordination
- Distributed shutdown orchestration
- Complex cluster logic

The project intentionally focuses on single-node reliability.

---

### Why a state machine?

Power failure handling is inherently stateful:

The system must know:

- Was power recently lost?
- Are VMs already shutting down?
- How much runtime remains?
- What stage is currently active?

A state machine provides:

- deterministic transitions
- predictable behavior
- simpler reasoning
- easier debugging

Alternative approaches considered:

Event-driven scripting: 
Rejected due to unpredictable ordering and race conditions.

Timer-based scripts: 
Rejected due to lack of persistent context.

Conclusion:

A finite state machine provided the clearest and safest model.

---

### Why continuous polling instead of NUT hooks?

Typical NUT usage:

```
UPS event → execute script
```

This approach limits decisions to discrete events.

nutcracker instead uses continuous evaluation:

```
poll UPS → evaluate → decide
```

Advantages:

- Runtime-aware decisions
- Grace delay implementation
- Progressive shutdown control
- Better recovery handling
- Communication failure tolerance

The trade-off is slightly higher polling frequency, which is acceptable due to minimal CPU usage.

---

### Why Bash?

Several alternatives were considered:

Python: 
Good structure but introduces runtime dependency.

Go: 
Excellent reliability but increases development complexity for a small tool.

Rust: 
Overkill for the problem domain.

Bash was chosen because:

- Already available on target systems
- Minimal footprint
- Simple deployment
- Native integration with system tools
- Adequate complexity for FSM logic

The key constraint was keeping the script structured enough to avoid typical Bash pitfalls.

---

### Why persistent state?

Without persistence:

Service restart during shutdown could cause:

- duplicate shutdown commands
- lost shutdown progress
- inconsistent VM ordering

State persistence allows:

```
restart → resume execution safely
```

State storage location:

```
/run/nut/nutcracker.state
```

Chosen because:

- tmpfs storage
- automatic cleanup on reboot
- fast access
- no disk wear

---

### Shutdown ordering strategy

VM shutdown ordering is critical.

Example failure scenario:

```
Storage VM shutdown
Application VM still running
→ filesystem corruption risk
```

nutcracker uses two categories:

DEP_VMS: 
Dependent services shut down first.

NON_DEP_VMS: 
Infrastructure services shut down last.

This model is intentionally simple to keep configuration manageable.

Alternative considered:

Automatic dependency detection: 
Rejected due to complexity and unpredictability.

Manual ordering is explicit and reliable.

---

### Graceful vs force shutdown

Shutdown must balance two risks:

Shutdown too early: 
Unnecessary downtime.

Shutdown too late: 
Battery exhaustion risk.

nutcracker uses staged escalation:

GRACEFUL: 
Attempt clean shutdown.

FORCE: 
Preserve battery by stopping remaining workloads.

HOST: 
Protect filesystem integrity.

This mirrors typical infrastructure drain strategies.

---

### Runtime-based decisions

UPS runtime estimates are not static.

Factors affecting runtime:

- Current VM load
- Shutdown progress
- UPS battery condition

nutcracker uses runtime thresholds instead of fixed timers:

Example:

```
runtime < FORCE_RUNTIME → escalate
```

This adapts behavior dynamically to current conditions.

---

### UPS communication failure handling

UPS communication loss does not necessarily mean power loss.

Possible causes:

- USB reset
- NUT restart
- Driver issues

nutcracker policy:

Communication loss alone never triggers shutdown.

Behavior:

Short failures: 
Ignored.

Medium failures: 
Logged.

Long failures: 
Warning logged.

Shutdown decisions continue based on last known state.

This prevents unnecessary shutdown from transient failures.

---

### Idempotent operations

Repeated shutdown commands must not cause instability.

Design approach:

All VM actions are safe if repeated.

Example:

```
shutdown already stopped VM → harmless
force stop already stopped VM → harmless
```

This simplifies logic and avoids race conditions.

---

### Timing model

Controller loop interval:

```
Default: 2 seconds
```

Chosen because:

- Responsive enough for runtime tracking
- Minimal CPU impact
- Avoid excessive UPS polling

Alternative considered:

1 second: 
More reactive but unnecessary.

5 seconds: 
Too slow for escalation accuracy.

2 seconds provided best balance.

---

### Failure tolerance strategy

nutcracker assumes failures can occur at any time:

- Service restart
- UPS read failure
- VM shutdown delays
- Unexpected VM exits

Design response:

- Persistent state 
- Conservative transitions 
- Safe retries 
- Final cleanup stages

This prioritizes correctness over speed.

---

### Why not parallel shutdown?

Parallel shutdown could reduce total time.

Rejected because:

- Dependency ordering becomes unclear
- Harder failure tracking
- Reduced observability
- More race conditions

Instead:

Controlled staggered shutdown was chosen.

---

### Recovery philosophy

When power returns:

nutcracker immediately resets state.

Reason:

Infrastructure operators prefer manual restart decisions.

Automatic VM restart is planned as a future feature but not default behavior.

---

### Development approach

Development followed an iterative design process:

- Define failure model
- Design state machine
- Implement skeleton
- Add graceful logic
- Add force logic
- Add persistence
- Test failure scenarios

Testing included:

- Simulated outages
- Runtime threshold testing
- Service restart testing
- Dependency ordering validation

---

### Lessons learned

Key technical observations during development:

- UPS runtime can change significantly as load drops.
- Service restart safety greatly simplifies recovery behavior.
- Bash requires careful handling of variable scope.
- Deterministic state machines simplify reliability logic.
- Failure simulation is essential for infrastructure tooling.

---

### Future evolution

Possible next improvements:

Online debounce handling: 
Avoid rapid NORMAL/OUTAGE transitions.

VM restart tracking: 
Restart only previously running VMs.

Outage statistics: 
Track outage duration and frequency.

Battery health estimation: 
Track runtime degradation.

Cluster awareness: 
Coordinate shutdown across nodes.

---

### Summary

nutcracker prioritizes:

- Predictability over speed
- Safety over convenience
- Deterministic behavior over automation

The goal is not to shut down quickly, but to shut down correctly.
