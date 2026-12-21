#!/bin/sh
# build.sh (archived) — compila o OpenTTY (jar/jad) com o SDKCLI.
#
# Uso (a partir de res/archive/sdkcli/):
#   ./build.sh                 compila como está local
#   ./build.sh --local         idem (sem git pull)
#   ./build.sh --lite          compila com o STUB lite do emulador (jar menor)
#                               e restaura o emulador completo ao final
#
# O build ativo é o build.sh da raiz, que usa JDK 8.

set -e

SDKCLI_DIR="$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)"
ROOT="$(CDPATH= cd -- "$SDKCLI_DIR/../.." && pwd)"
cd "$ROOT"

LITE=0
LOCAL=0
for arg in "$@"; do
    case "$arg" in
        --lite)  LITE=1 ;;
        --local) LOCAL=1 ;;
        *) echo "build.sh: flag desconhecida '$arg' (use --lite ou --local)" >&2; exit 2 ;;
    esac
done

[ "$LOCAL" -eq 1 ] || { echo "=> git pull --ff-only"; git pull --ff-only; }

# Marker do stub lite: "ELF Lite" só existe no res/archive/elf/Lite.java.
if grep -q "ELF Lite" "$ROOT/src/ELF.java"; then
    WAS_LITE=1
else
    WAS_LITE=0
fi

# Garante o modo desejado para a build (swap_lite alterna o estado).
if [ "$LITE" -eq 1 ] && [ "$WAS_LITE" -eq 0 ]; then
    echo "=> ativando stub lite do emulador"
    "$ROOT/res/swap_lite.sh"
fi
if [ "$LITE" -eq 0 ] && [ "$WAS_LITE" -eq 1 ]; then
    echo "=> restaurando emulador completo (estava em lite)"
    "$ROOT/res/swap_lite.sh"
fi

# O SDKCLI compila/preverifica dentro de build/, mas nunca limpa:
# restam classes stale (ex.: ELF$1 do emulador full) e elas vazam
# para jars lite. Limpa sempre antes de compilar.
rm -rf "$ROOT/build/compiled" "$ROOT/build/preverified"

java -jar "$SDKCLI_DIR/sdkcli.jar" "$ROOT/" OpenTTY.jar OpenTTY.jad

# Sanidade: o jar não pode conter a classe anônima do emulador full no modo lite.
if [ "$LITE" -eq 1 ]; then
    if unzip -l "$ROOT/dist/OpenTTY.jar" | grep -q 'ELF\$1.class'; then
        echo "build.sh: ERRO - ELF\$1.class vazou para o jar lite" >&2
        exit 2
    fi
fi

mkdir -p /var/www/opentty/dist/debug
mv "$ROOT"/dist/OpenTTY.* /var/www/opentty/dist/debug
echo "=> dist copiado para /var/www/opentty/dist/debug"

# Nunca deixa a árvore em modo lite sem pedido explícito futuro.
if [ "$LITE" -eq 1 ] && [ "$WAS_LITE" -eq 0 ]; then
    cd "$ROOT"
    echo "=> restaurando emulador completo"
    "$ROOT/res/swap_lite.sh"
fi
