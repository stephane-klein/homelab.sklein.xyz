#!/usr/bin/env bash
set -euo pipefail

kubectl cnpg psql kaneo-cluster -n kaneo
