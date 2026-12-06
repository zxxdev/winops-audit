# Architecture decision records

Each record explains one decision: the problem, the options considered, what was chosen and what it
costs. New records copy [template.md](template.md) and take the next number.

| #                                        | Decision                                                  | Status   |
| ---------------------------------------- | --------------------------------------------------------- | -------- |
| [0001](0001-read-only-module.md)         | Keep the module read-only                                 | accepted |
| [0002](0002-software-from-the-registry.md) | Read installed software from the registry, not Win32_Product | accepted |
| [0003](0003-chain-judged-by-what-the-server-sends.md) | Judge the certificate chain by what the server sends | accepted |
| [0004](0004-folder-permissions-judged-by-sid.md) | Judge folder permissions by SID, where they were set | accepted |
| [0005](0005-active-directory-tested-against-samba.md) | Test the Active Directory rules against a Samba domain in a container | accepted |
| [0006](0006-privileged-groups-walked-down.md) | Walk the privileged groups down, primary groups included | accepted |
