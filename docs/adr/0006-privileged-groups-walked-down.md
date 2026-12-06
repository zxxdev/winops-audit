# 0006. Walk the privileged groups down, primary groups included

- **Status:** accepted
- **Date:** 2026-12-06

## Context

Rule AD-003 lists every account that holds a privileged group of the domain (Domain Admins,
Administrators and six more, found by SID): as a direct member, through groups inside groups, or
through its primary group. For each one it has to say how the account gets there, because that is
what someone has to change to take the privilege away.

Constraints:

- **Read only, with an ordinary account.** Nothing the rule needs may require more rights than a
  normal user of the domain has.
- **Groups can contain each other**, directly or through others. The walk must end anyway.
- **The primary group lists nobody.** A user whose `primaryGroupID` is 512 is a member of Domain
  Admins, but appears neither in the group's `member` attribute nor in its own `memberOf`. The test
  lab has that case (`paul.primary`).
- **Groups can be large.** The `member` attribute of a big group is not returned whole: the server
  sends it in slices (ranged retrieval), and each slice has to be asked for.

## Options

1. **The server's in-chain search.** `(memberOf:1.2.840.113556.1.4.1941:=<group>)` asks the server
   for every account under a group, nested groups included, and it does not loop. One search per
   group. But it does not see the primary group (checked against the lab: it misses
   `paul.primary`, on Samba as on Windows), and it says that an account is in, not through which
   groups.
2. **Read the `member` attribute of each group and follow it.** The path comes for free. But a
   large group comes in slices that need their own requests, each member is only a name that needs
   another read to know whether it is a user or a group, and the primary group is still missing.
3. **Walk down, asking who is in each group.** For each group, one paged search
   `(|(memberOf=<group>)(primaryGroupID=<RID>))` returns everything in it, by member list or by
   primary group, with what the rule needs to judge it: name, SID, kind and flags. Paging works for
   any size, so there are no slices. The walk, the protection against loops and the path are ours
   to write and to test.

## Decision

Option 3. `Get-PrivilegedMemberFinding` walks breadth first from each privileged group, remembers
the groups it has visited, and reports each account once per privileged group, by the first path
it finds, which breadth first makes the shortest. The in-chain search of option 1 is kept in the
lab tests as an independent check: every account it finds must be reported, and the only one
added must be the one in through its primary group.

## Consequences

- **What we gain.** Members through the primary group are found. Every finding carries its path
  (`Lab-Helpdesk-Leads > Lab-IT-Admins > Domain Admins`). Group size does not matter, and the same
  standard attributes work on Windows and on Samba. The walk takes the search as a script block,
  so it is tested without a directory: nested groups, loops, the primary group of a nested group,
  disabled accounts.
- **What it costs.** One search per group visited, instead of one per privileged group. The walk
  only goes down from the eight privileged groups, so the number of searches is the number of
  groups under them.
- **A privileged group inside another one** (Domain Admins is in Administrators) is not walked into
  from the outer one: its members are reported once, at that group, which is also where removing
  them takes the privilege away from both.
- **What it does not see.** Only the domain the server holds is searched: an account of another
  domain or forest that is a member of a privileged group is not reported. Neither is power given
  in other ways, such as permissions on the directory itself.
- **What would make us revisit it.** A directory where the number of searches becomes a problem.
  Then the in-chain search could find the accounts first, and the walk would only run to find the
  path of those.
