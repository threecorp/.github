#!/usr/bin/env bash
# Prints a new private key made of random bytes, for the tests to commit and
# expect gitleaks to find. The header is put together at run time, so no file
# in this repository holds a key gitleaks would report.
set -euo pipefail

printf '%s\n' "-----BEGIN RSA PRIV""ATE KEY-----"
head -c 600 /dev/urandom | base64 | fold -w 64
printf '%s\n' "-----END RSA PRIV""ATE KEY-----"
