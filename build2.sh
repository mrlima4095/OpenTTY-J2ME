#!/usr/bin/env bash
# Compatibility wrapper: JDK 8 compilation is now the default in build.sh.
exec "$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/build.sh" "$@"
