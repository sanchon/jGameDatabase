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

TMPREPO="$(mktemp -d)"
git -C "$TMPREPO" init -q -b otra && git -C "$TMPREPO" -c user.name=t -c user.email=t@t commit -q --allow-empty -m base
git -C "$TMPREPO" update-ref refs/remotes/origin/master HEAD
git -C "$TMPREPO" symbolic-ref refs/remotes/origin/HEAD refs/remotes/origin/master
comprobar "rama principal sale de origin/HEAD" master "$(cd "$TMPREPO" && rama_principal)"

# --- levantar_y_comprobar con un docker falso -------------------------------------------
STUB="$(mktemp -d)"; trap 'rm -rf "$TMPREPO" "$STUB"' EXIT
stub_docker() {  # stub_docker UP_FALLA(0/1) VERSION
    rm -f "$STUB/llamadas" "$STUB/ups"
    cat >"$STUB/docker" <<EOS
#!/bin/bash
echo "\$*" >> "$STUB/llamadas"
if [[ "\$1" == compose && "\$*" == *" up -d "* ]]; then
    n=\$(cat "$STUB/ups" 2>/dev/null || echo 0); echo \$((n+1)) > "$STUB/ups"
    [[ "$1" == 1 && "\$n" == 0 ]] && exit 1
fi
[[ "\$1 \$2" == "inspect -f" ]] && echo healthy
[[ "\$1" == exec ]] && echo '{"status":"ok","version":"$2","commit":"abc1234"}'
exit 0
EOS
    chmod +x "$STUB/docker"
}
levantar() {  # imprime la salida y RC=n
    (PATH="$STUB:$PATH"; COMPOSE_FILE=/c.yml; levantar_y_comprobar v9.9.9 abc1234) 2>&1 && echo RC=0 || echo RC=$?
}
restauro() { grep -qx "tag jgamedatabase:anterior jgamedatabase:local" "$STUB/llamadas" && echo si || echo no; }

stub_docker 0 v9.9.9; salida="$(levantar)"
comprobar "despliegue correcto sale con 0"       RC=0 "$(tail -1 <<<"$salida")"
comprobar "despliegue correcto no restaura"      no   "$(restauro)"
stub_docker 1 v9.9.9; salida="$(levantar)"
comprobar "up -d que falla sale con 1"           RC=1 "$(tail -1 <<<"$salida")"
comprobar "up -d que falla vuelve a :anterior"   si   "$(restauro)"
stub_docker 0 v0.0.0-otra; salida="$(levantar)"
comprobar "versión distinta sale con 1"          RC=1 "$(tail -1 <<<"$salida")"
comprobar "versión distinta vuelve a :anterior"  si   "$(restauro)"

comprobar "imagen JDK de los tests = etapa build del Dockerfile" \
    "$(sed -nE 's/^FROM (eclipse-temurin:[^ ]+) AS build$/\1/p' docker/Dockerfile)" "$(imagen_jdk)"

if (( FALLOS > 0 )); then echo "$FALLOS fallo(s)"; exit 1; fi
echo "todos los tests pasan"
