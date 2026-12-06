#!/usr/bin/env python3
"""Creates the objects of the test lab from seed.json, before Samba starts.

Runs inside the lab container, called by start.sh, against the directory database on disk:
samba-tool and ldbmodify work on the files directly, so nothing has to wait for the server.
Every object and every value comes from seed.json; the only things made here are the dates,
which are relative to now, so "400 days ago" stays true whatever day the lab starts.

The date of the last sign-in (lastLogonTimestamp) is written by the domain controller itself
and cannot be set over LDAP. Here the database is opened locally, as the system, which is the
only way to sow an account that looks unused.
"""

import json
import os
import subprocess
import sys
import time

SAM = "/var/lib/samba/private/sam.ldb"
MANIFEST = "/lab/seed.json"

# Seconds between 1601-01-01, where Windows counts time from, and 1970-01-01.
EPOCH_DIFFERENCE = 11644473600


def run(*args, stdin=None):
    """Runs a command and stops the seeding if it fails."""
    result = subprocess.run(args, input=stdin, text=True, capture_output=True)
    if result.returncode != 0:
        sys.exit(f"seed: {' '.join(args[:3])} failed:\n{result.stdout}{result.stderr}")


def replace_attribute(dn, attribute, value):
    """Sets one attribute in the local database, as the system."""
    ldif = f"dn: {dn}\nchangetype: modify\nreplace: {attribute}\n{attribute}: {value}\n"
    run("ldbmodify", "-H", SAM, stdin=ldif)


def filetime(days_ago):
    """A moment some days ago as a Windows FILETIME: 100-nanosecond steps since 1601, in UTC."""
    seconds = time.time() - days_ago * 86400
    return int((seconds + EPOCH_DIFFERENCE) * 10_000_000)


def main():
    with open(MANIFEST, encoding="utf-8") as file:
        manifest = json.load(file)
    base = manifest["domain"]["baseDn"]
    reader_password = os.environ["LAB_READER_PASSWORD"]
    run_id = os.environ["LAB_RUN_ID"]

    for ou in manifest["organizationalUnits"]:
        run("samba-tool", "ou", "add", f"{ou},{base}")
    # The id of this run, where the tests can read it: proof that they talk to the lab that
    # was just started and not to an older one.
    replace_attribute(f"OU=Lab,{base}", "description", run_id)

    for user in manifest["users"]:
        if user.get("builtIn"):
            # Made by the provision itself, like the Administrator account: only listed, so the
            # tests know what the rules must say about it.
            continue
        name = user["name"]
        password = [reader_password] if user.get("reader") else ["--random-password"]
        run("samba-tool", "user", "add", name, *password,
            f"--userou={user['ou']}", f"--description={user['why']}")
        if user.get("passwordNeverExpires"):
            run("samba-tool", "user", "setexpiry", name, "--noexpiry")
        for spn in user.get("servicePrincipalNames", []):
            run("samba-tool", "spn", "add", spn, name)
        if "lastLogonDaysAgo" in user:
            dn = f"CN={name},{user['ou']},{base}"
            replace_attribute(dn, "lastLogonTimestamp", filetime(user["lastLogonDaysAgo"]))

    # Groups first, members after: the two halves of the loop must both exist before either
    # can contain the other.
    for group in manifest["groups"]:
        if not group.get("builtIn"):
            run("samba-tool", "group", "add", group["name"],
                f"--groupou={group['ou']}", f"--description={group['why']}")
    for group in manifest["groups"]:
        if group["members"]:
            run("samba-tool", "group", "addmembers", group["name"], ",".join(group["members"]))

    # A primary group can only be one the user is already in. Making it the primary group
    # takes the user out of the group's member list, as Windows does.
    for user in manifest["users"]:
        if "primaryGroup" in user:
            run("samba-tool", "group", "addmembers", user["primaryGroup"], user["name"])
            run("samba-tool", "user", "setprimarygroup", user["name"], user["primaryGroup"])

    for computer in manifest["computers"]:
        if computer.get("builtIn"):
            continue
        account = f"{computer['name']}$"
        run("samba-tool", "computer", "add", computer["name"],
            f"--computerou={computer['ou']}", f"--description={computer['why']}")
        # samba-tool leaves a new computer account disabled; a joined server is enabled.
        run("samba-tool", "user", "enable", account)
        if computer["trustedForDelegation"]:
            run("samba-tool", "delegation", "for-any-service", account, "on")

    print(f"seed: {len(manifest['users'])} users, {len(manifest['groups'])} groups, "
          f"{len(manifest['computers'])} computers from {MANIFEST}")


if __name__ == "__main__":
    main()
