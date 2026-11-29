# 0005. Test the Active Directory rules against a Samba domain in a container

- **Status:** accepted
- **Date:** 2026-11-29

## Context

Rules AD-001 to AD-004 audit Active Directory: unused accounts, passwords that never expire,
privileged groups (nested ones included) and unconstrained delegation. To show that each rule finds
its case, and nothing else, the tests need a real directory with those problems in it, and a
healthy twin next to each one that must not be reported.

Constraints:

- **Never a real company's directory.** Every name is made up (`contoso.test`), and the module is
  never pointed at anything from work.
- **The same on every run, from one command,** on a laptop and in CI, without licences.
- **CI runs on GitHub's runners.** The Linux ones run Linux containers; the Windows ones cannot.
- **The module only reads.** The lab must be filled by something else.

## Options

1. **A Windows Server domain controller in a virtual machine.** The real thing: group policy,
   AD Web Services, the `ActiveDirectory` module. But it needs a licence or an evaluation that
   expires, takes many minutes and gigabytes to start, and cannot run in CI. Tests would depend
   on a machine only one person has.
2. **Mocks only.** Fast and everywhere, but they test the code against what we think a directory
   returns, which is exactly what is in doubt: paging, matching rules, primary groups.
3. **Samba as a domain controller in a container.** Samba speaks the same LDAP and holds the same
   schema and attributes. It starts from one command (LabUp prints how long it took) and runs in
   CI. It is not Windows, and the differences have to be written down.

## Decision

Option 3. `lab/` builds a container from Debian's official image, pinned by digest, with Debian's
own Samba packages, and makes a new domain on every start. `lab/seed.json` describes every object
and the rules that must find it; the same file fills the lab and tells the tests what to expect.
The module reads it over LDAPS with the LDAP client of .NET, the same code that will read a real
domain.

## Consequences

- **What we gain.** Integration tests against a real directory server on every pull request, with
  a lab nobody has to keep: no volume, so nothing survives a restart. The module reads the
  directory over LDAP, which works on Windows and on Linux.
- **What cannot be tested here:**
  - **Group policy**: Samba keeps the policy files but applies nothing.
  - **AD Web Services** (port 9389), which Microsoft's `ActiveDirectory` module talks to: Samba does
    not have it. The module does not use it, but anyone comparing results with `Get-ADUser` must
    run that on Windows.
  - **More than one domain controller.** `lastLogon` is kept by each controller and not
    replicated, so a real audit would have to ask them all; with one controller that cannot be
    shown. AD-001 uses `lastLogonTimestamp`, which is replicated (up to 14 days late).
  - **How `lastLogonTimestamp` gets there.** It is written by the controller when someone signs
    in, and cannot be set over LDAP. The lab writes it straight into Samba's database before the
    server starts, as if those sign-ins had happened.
  - **Windows' own limits and quirks**: the 1,000-entry limit that makes paging necessary, and
    any LDAP behaviour where Samba and Windows differ. The module always pages, and the tests check
    that every page arrives, but not that Windows would cut a search without it.
  - **The Windows LDAP client.** CI's Windows runners cannot run the lab, so the LDAP code runs
    against it on Linux only. On Windows, a CA the system does not trust (like the lab's) has to
    go in the Windows certificate store; `-TrustedCertificateDirectory` stops with an error there.
- **Found while building it, and worth knowing for the rules:** Samba supports the bitwise
  matching rule (`userAccountControl:1.2.840.113556.1.4.803:=524288` finds delegation) and the
  in-chain one (`memberOf:1.2.840.113556.1.4.1941:=...` follows nested groups and does not loop).
  The in-chain search does not find a member through the primary group (`paul.primary`), as on
  Windows, so AD-003 has to check `primaryGroupID` too.
- **What to watch.** The Samba packages come from Debian's stable release at build time, not
  pinned to a version; a Samba update could change what the lab answers. The tests would show it,
  and the image digest is raised by pull request. The container writes the permissions Samba keeps
  on files to a database (`xattr_tdb`) instead of extended attributes, which a container without
  privileges cannot write; that only affects file shares, which the lab does not use.
- **What would make us revisit it.** A rule that depends on something Samba does not do, such as
  group policy. Then that rule would get a Windows Server test of its own, outside CI.
