# 0004. Judge folder permissions by SID, where they were set

- **Status:** accepted
- **Date:** 2026-11-28

## Context

Rules ACL-001 to ACL-003 audit the NTFS permissions of a folder tree: broken inheritance, entries
for users instead of groups, and full control where modify would do. Three things make this harder
than it looks:

- **Names are not stable.** The same group is BUILTIN\Administrators on an English Windows and
  BUILTIN\Administradores on a Spanish one; an account that was deleted has no name at all. A rule
  that compares names fails on half the servers it meets.
- **One entry, many folders.** A permission set on a share is inherited by every folder below it.
  Reporting it on each one buries the one place where somebody has to change it.
- **Permissions only exist on Windows**, and the module is developed and tested on Linux too.

The rules also have legitimate exceptions (administrators and SYSTEM need full control; a share
usually breaks inheritance at its top on purpose). Without them, the report fills with noise and
nobody reads it.

## Options

1. **`Get-Acl` and compare names**, as most scripts do. Simple, but breaks on a Windows in another
   language, cannot classify a deleted account, and needs a lookup of every entry just to print it.
2. **Read the access list with the identities as SIDs, and compare SIDs.** Exceptions are well-known
   SIDs (S-1-5-32-544, S-1-5-18, S-1-3-0), the same everywhere. Whether a SID is a user or a group
   is asked to Windows (`LookupAccountSid`, the call the Security tab makes), one SID at a time and
   once per run. Needs a few lines of interop code.
3. **Ask `Win32_Account` for the type of each identity.** No interop, but a query on that class in a
   domain can enumerate every account of the domain: slow and heavy on the domain controllers.

## Decision

Option 2. The reader asks Windows for the access list only (not the owner, not the audit list,
which needs a privilege) and turns it into plain data: SIDs as text and rights as the raw number.
Pure functions judge that data, so every rule is tested on Linux with prepared folders, and the
reader is tested on the Windows CI against a tree with real permissions.

How the rules read the entries:

- An inherited entry is judged on the folder where it was set, not on every folder below. At the
  root of the audit, where it was set is outside the audit, so the root judges what it inherits.
- ACL-003 looks for what full control adds to modify, the right to change the permissions or to
  take ownership, rather than for the name "full control". Generic rights are expanded first, so
  "generic all" counts as full control.
- Deny entries are not judged: they take access away.
- A SID that Windows cannot look up is Unknown, never a user.
- A folder that cannot be read or listed writes a non-terminating error and the walk goes on, as
  the other cmdlets of the module do with a store or a server that fails.

## Consequences

- The rules give the same answer on a Windows in any language, and a deleted account still shows,
  as its SID.
- Each problem is reported once, on the folder where it can be fixed.
- `Resolve-AccountSid` compiles a small C# class the first time it runs (about a second).
- Only folders are read, not files, and the permissions of the share itself are not read; both are
  in the README's limitations. Explicit deny entries are not reported.
- Accounts are looked up on the computer that runs the audit. If it cannot reach a domain
  controller, domain accounts come out as Unknown; on a path of another server, so do that
  server's local accounts. ACL-002 then misses them rather than guessing. Asking the server of
  the path instead belongs with the remote, at-scale work.
- Junctions, symbolic links and every other reparse point are skipped, with a warning: a DFS
  link can lead to another server, and a folder left out must never look like a clean one.
