#!/usr/bin/env bash
# Tests de las funciones de tools/desplegar.sh (se cargan con source, sin ejecutar main).
# Uso: bash tools/desplegar_test.sh   (exit 0 si todo pasa)
set -uo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
# shellcheck source=tools/desplegar.sh
source tools/desplegar.sh

FALLOS=0
comprobar() {  # comprobar DESCRIPCION ESPERADO OBTENIDO
    if [[ "$2" == "$3" ]]; then
        printf 'ok    %s\n' "$1"
    else
        printf 'FALLO %s: esperado «%s», obtenido «%s»\n' "$1" "$2" "$3"
        FALLOS=$((FALLOS + 1))
    fi
}

comprobar "patch sube el último número"     v1.10.2 "$(siguiente_version patch v1.10.1 v1.9.0)"
comprobar "menor sube el del medio"          v1.11.0 "$(siguiente_version menor v1.10.1)"
comprobar "mayor sube el primero"            v2.0.0  "$(siguiente_version mayor v1.10.1)"
comprobar "orden numérico, no alfabético"    v1.10.2 "$(siguiente_version patch v1.9.0 v1.10.1 v1.10.0)"
comprobar "sin tags empieza en v0.0.1"       v0.0.1  "$(siguiente_version patch)"
comprobar "ignora tags que no son vX.Y.Z"    v1.2.4  "$(siguiente_version patch v1.2.3 v1.10.1-rc1 x1.2.3)"

TMPREPO="$(mktemp -d)"; trap 'rm -rf "$TMPREPO"' EXIT
git -C "$TMPREPO" init -q -b otra && git -C "$TMPREPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
git -C "$TMPREPO" update-ref refs/remotes/origin/master HEAD
git -C "$TMPREPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
comprobar "rama principal sale de origin/HEAD" master "$(cd "$TMPREPO" && rama_principal)"

if (( FALLOS > 0 )); then echo "$FALLOS fallo(s)"; exit 1; fi
echo "todos los tests pasan"
