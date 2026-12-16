# 0008. Audit many computers from one console, over WinRM, in a pool of runspaces of its own

- **Status:** accepted
- **Date:** 2026-12-14

## Context

An administrator does not audit one computer: they audit a list, an OU, a whole site. Run one
after another, a computer that is off makes everyone wait for its timeout, and a hundred servers
take as long as the slowest ones added together. `Get-WinOpsAuditComputer` audits many computers
at once, from the console of whoever runs it.

Constraints:

- **Nothing installed on the computers,** and nothing changed there (ADR 0001): only reading.
- **A computer that fails never stops the others,** and says why: off, refused, too slow, or
  something else.
- **Never more computers at once than asked,** whatever else runs in the same session.
- **No password in clear**: not in a script, not in the output, not in a verbose message.

## Options

How to reach each computer:

1. **`Invoke-Command`**, PowerShell remoting. Built-in fan-out with a throttle. But the code runs
   on the target, so the module, or the code, has to get there and the remoting endpoint has to
   let it run; what comes back is deserialized copies of the objects.
2. **CIM over WinRM** (`New-CimSession`, then `Get-CimInstance -CimSession`). Only reads WMI
   classes, as the local inventory already does, so the same code serves both. Nothing to install:
   WinRM is on by default on Windows Server. Only what CIM can read is reachable.

How to run them at the same time:

1. **`Start-ThreadJob`.** Simple, but its throttle is global to the PowerShell session: measured
   while choosing, a first call with a limit of 2 left a later call without a limit running 2 jobs
   and queueing the other 4. One call would change the next one, and the user's own jobs.
2. **`ForEach-Object -Parallel`.** Its limit belongs to the call, but its timeout covers the whole
   pipeline, not each item, and each runspace starts empty, without the module's private helpers.
3. **A pool of runspaces of its own** (`RunspacePool`), made and closed by each call. The limit is
   that call's alone; each computer gets its own timeout because the engine decides when each one
   starts; the work runs bound to the module, private helpers included. More code to own: the
   wait loop, stopping and closing.

## Decision

CIM over WinRM, run in a pool of runspaces of its own (`Get-ParallelResult`). This computer
connects to each target directly, as a star: no target is asked to reach another one, so the
credential never has to travel beyond the computer it is sent to (no second hop, no CredSSP).

## Consequences

- **What we gain.**
  - The same inventory as `Get-WinOpsAuditInventory`, from the same code, on any number of
    computers.
  - One row per computer, Ok or not, and the rows come as each computer ends. The status comes
    from the error itself: its category, the .NET exception types inside it and the Windows error
    codes (HRESULT), so a wrong password and a computer that is off are told apart in any language.
  - The credential reaches each runspace as the same object, in the same process: it is never
    serialized or turned into text. A SecretManagement vault can hold it, with `-SecretName`; the
    module does not require SecretManagement, and looks for it only then.
- **What we give up, or what gets harder.**
  - **A stuck computer cannot always be stopped at once.** Its runspace is told to stop and left
    behind, and its place goes to the next computer; the pool grows by one so the abandoned one
    does not take a place. Until WinRM's own operation timeout (the same `-TimeoutSeconds`) ends
    the call, the process can hold more threads than the limit.
  - **No progress bar, and no prompts**: the pool runs with a host that has no user interface, so
    work that would ask something fails instead of waiting for an answer nobody will type.
  - **Code coverage does not see the work**: Pester measures the runspace it runs in, not the
    pool's. The engine is covered by what it returns, not by the coverage figure.
- **What was tested, and what was not.**
  - The engine, on Linux and on Windows, with made-up work: the limit is reached and never passed,
    a stuck target is cut off and the others go on, failures are told apart, results stream, the
    caller can stop reading, the credential is never written.
  - Over WinRM, only on CI's Windows runner, which audits itself: WinRM turned on, a local
    administrator with a random password kept in a SecretStore vault, `localhost` and `*.invalid`
    in TrustedHosts. It shows Ok, NoResponse (a `.invalid` name, which never resolves) and
    AccessDenied (a wrong password) for real, and an Error naming TrustedHosts for a name outside
    it: outside a domain, WinRM refuses such a name before looking it up.
  - **Not tested against a real fleet**: no domain, so no Kerberos; no firewall or slow link
    between computers; no TimedOut from a real computer. Outside a domain, a local account also
    needs `LocalAccountTokenFilterPolicy`, which RemoteUp sets on the throwaway runner only.
- **What would make us revisit it.** A check that needs to run code on the target, which CIM cannot
  do (then `Invoke-Command`, with the module installed there), or fleets of thousands, where a pull
  from one console is the wrong shape and each computer should report on its own schedule.
