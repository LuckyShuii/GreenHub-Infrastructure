#!/usr/bin/env bash
# Set (or rotate) the break-glass console password in an env vault — docs/drp/README.md §4.
#
#   make breakglass-password ENV=production
#
# Asks for the password (or generates one), hashes it locally with SHA-512 crypt, and writes
# ONLY the hash into the vault as vault_breakglass_password_hash. The clear password never
# touches the disk and never reaches the repository: it goes into the admins' password
# managers, nowhere else.
#
# The vault is decrypted into a 0700 temp directory for the few milliseconds of the edit —
# the same thing `ansible-vault edit` does — and the plaintext is removed on every exit path.
set -euo pipefail

vault="${1:?usage: $0 inventories/<env>/group_vars/all/vault.yml}"
key=vault_breakglass_password_hash

[ -f "$vault" ] || { echo "no vault at ${vault}" >&2; exit 1; }
command -v openssl >/dev/null || { echo "openssl is required" >&2; exit 1; }
command -v ansible-vault >/dev/null || { echo "ansible-vault is required" >&2; exit 1; }

read_secret() {
	local prompt="$1" value
	if [ -t 0 ]; then
		read -r -s -p "$prompt" value
		echo >&2
	else
		IFS= read -r value
	fi
	printf '%s' "$value"
}

echo "Break-glass password for ${vault}" >&2
echo "Leave empty to generate a random one (shown once, store it right away)." >&2
password="$(read_secret 'Password: ')"
if [ -z "$password" ]; then
	# 24 random bytes in base64: ~32 typeable characters, no quote or shell metacharacter.
	password="$(openssl rand -base64 24)"
	generated=1
else
	confirm="$(read_secret 'Again: ')"
	[ "$password" = "$confirm" ] || { echo "passwords differ, nothing changed" >&2; exit 1; }
	unset confirm
	generated=0
fi
if [ "${#password}" -lt 16 ]; then
	echo "at least 16 characters: this password opens a sudoer at the console" >&2
	exit 1
fi

# -stdin, never an argument: an argument is visible to every user in `ps`.
hash="$(printf '%s' "$password" | openssl passwd -6 -stdin)"
# shellcheck disable=SC2016  # a literal $6$ prefix, nothing to expand
case "$hash" in
	'$6$'*) ;;
	*) echo "openssl did not produce a SHA-512 crypt hash" >&2; exit 1 ;;
esac

workdir="$(umask 077 && mktemp -d)"
trap 'rm -rf "$workdir"' EXIT
plain="${workdir}/vault.yml"

ansible-vault decrypt --output "$plain" "$vault" >/dev/null
# Replace the key if it is there, append it otherwise. Single quotes: a crypt hash is made
# of [A-Za-z0-9./$] only, so it can never contain one, and YAML then takes it verbatim.
grep -v "^${key}:" "$plain" >"${plain}.new" || true
printf "%s: '%s'\n" "$key" "$hash" >>"${plain}.new"
ansible-vault encrypt --output "$vault" "${plain}.new" >/dev/null

# Read it back through the vault rather than trusting the edit.
count="$(ansible-vault view "$vault" | grep -c "^${key}: '\\\$6\\\$")"
[ "$count" -eq 1 ] || { echo "vault check failed (${count} entries)" >&2; exit 1; }

echo "OK: ${key} written to ${vault}." >&2
if [ "$generated" -eq 1 ]; then
	echo >&2
	echo "Generated password — store it NOW in your password manager and Oriane's, then clear" >&2
	echo "this terminal. It is shown once and kept nowhere else:" >&2
	echo >&2
	echo "    ${password}" >&2
	echo >&2
fi
echo "Next: commit the vault (PR), then on the server: make deploy ENV=<env> ARGS=\"--tags breakglass\"" >&2
