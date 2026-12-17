#!/usr/bin/env bash
# Despliega jgamedatabase en producción (srv3) con versión, tag y release.
#
#   tools/desplegar.sh                 despliega subiendo el patch (v1.10.1 → v1.10.2)
#   tools/desplegar.sh --menor         sube el número del medio (→ v1.11.0)
#   tools/desplegar.sh --mayor         sube el primero (→ v2.0.0)
#   tools/desplegar.sh --dry-run       calcula y enseña todo sin desplegar ni publicar
#
# Pasos: rama principal (master) limpia y al día, tests (Gradle en un contenedor JDK (el de la etapa build del Dockerfile): srv3 no tiene Java),
# guardar la imagen actual como jgamedatabase:anterior, construir con --pull y levantar con la
# versión dentro, esperar a healthy y comprobar que /api/version devuelve esa versión y commit.
# Solo entonces: tag anotado, push y release (el tag dispara además los workflows de Docker Hub
# y de ejecutables de escritorio). Si falla después de levantar, vuelve a la imagen anterior y
# sale con 1, sin tag. Mismo contrato que tools/desplegar.sh de plan-estudio.
#
# Variables opcionales: COMPOSE_FILE, SERVICIO, CONTENEDOR, IMAGEN.
# ESPERADO_FORZADO (solo para probar la vuelta atrás): versión esperada falsa.
set -euo pipefail

COMPOSE_FILE="${COMPOSE_FILE:-$HOME/microserver/docker-compose.yml}"
SERVICIO="${SERVICIO:-jgamedatabase}"
CONTENEDOR="${CONTENEDOR:-jgamedatabase}"
IMAGEN="${IMAGEN:-jgamedatabase}"
ESPERA_SALUD_S=240

info() { printf '==> %s\n' "$*"; }
falla() { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

# siguiente_version NIVEL [tag existente...]   NIVEL = patch | menor | mayor
# Toma el mayor vX.Y.Z (orden numérico; ignora lo que no sea exactamente vX.Y.Z) y sube el nivel.
siguiente_version() {
    local nivel="$1"; shift
    local tag ma=0 mi=0 pa=0 hay=0
    for tag in "$@"; do
        [[ "$tag" =~ ^v([0-9]+)\.([0-9]+)\.([0-9]+)$ ]] || continue
        local a="${BASH_REMATCH[1]}" b="${BASH_REMATCH[2]}" c="${BASH_REMATCH[3]}"
        if (( hay == 0 || a > ma || (a == ma && b > mi) || (a == ma && b == mi && c > pa) )); then
            ma=$a mi=$b pa=$c hay=1
        fi
    done
    case "$nivel" in
        mayor) echo "v$((ma + 1)).0.0" ;;
        menor) echo "v$ma.$((mi + 1)).0" ;;
        patch) echo "v$ma.$mi.$((pa + 1))" ;;
        *) falla "nivel desconocido: $nivel" ;;
    esac
}

# Tests con Gradle en un contenedor JDK (el de la etapa build del Dockerfile), como el usuario actual. La caché va en una carpeta
# del host (un volumen con nombre lo crea Docker como root y el usuario no podría escribir).
pasar_tests() {
    local cache="${GRADLE_CACHE:-$HOME/.cache/jgamedatabase-gradle}" imagen
    imagen="$(imagen_jdk)"
    [[ -n "$imagen" ]] || falla "no encuentro la imagen JDK de la etapa build en docker/Dockerfile"
    mkdir -p "$cache"
    docker run --rm --user "$(id -u):$(id -g)" -e HOME=/tmp -e GRADLE_USER_HOME=/gradle \
        -v "$cache":/gradle -v "$PWD":/w -w /w \
        "$imagen" ./gradlew test --no-daemon -q
}

# La misma imagen JDK (fijada por digest, la actualiza Dependabot) que la etapa build del Dockerfile.
imagen_jdk() {
    sed -nE 's/^FROM (eclipse-temurin:[^ ]+) AS build$/\1/p' docker/Dockerfile
}

# Rama principal del remoto (este repo usa master), según origin/HEAD.
rama_principal() {
    git symbolic-ref --short refs/remotes/origin/HEAD 2>/dev/null | sed 's#^origin/##'
}

exigir() {
    if [[ "$DRY_RUN" == 1 ]]; then printf 'AVISO (dry-run): %s\n' "$*"; else falla "$*"; fi
}

esperar_salud() {
    local limite=$((SECONDS + ESPERA_SALUD_S)) estado=""
    while (( SECONDS < limite )); do
        estado="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}sin-healthcheck{{end}}' "$CONTENEDOR" 2>/dev/null || true)"
        [[ "$estado" == healthy ]] && return 0
        sleep 3
    done
    echo "estado final: ${estado:-desconocido}" >&2
    return 1
}

# /api/version desde dentro del contenedor (sin Traefik ni Authelia): "status version commit".
api_version() {
    docker exec "$CONTENEDOR" curl -fsS http://127.0.0.1:8080/api/version \
        | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("status"), d.get("version"), d.get("commit"))'
}

# Vuelve a levantar la imagen guardada como :anterior. Devuelve 1 si no puede.
restaurar_anterior() {
    if ! docker image inspect "$IMAGEN:anterior" >/dev/null 2>&1; then
        echo "no hay imagen $IMAGEN:anterior a la que volver" >&2
        return 1
    fi
    info "Volviendo a la imagen anterior"
    docker tag "$IMAGEN:anterior" "$IMAGEN:local"
    docker compose -f "$COMPOSE_FILE" up -d --no-build "$SERVICIO"
    esperar_salud
}

# Tras levantar: si algo falla, restaurar y salir con 1 (sin tag).
falla_tras_levantar() {
    printf 'ERROR: %s\n' "$*" >&2
    if restaurar_anterior; then
        echo "La versión anterior vuelve a estar en marcha; no se etiqueta nada." >&2
    else
        echo "¡No se pudo restaurar la versión anterior! Revisar $CONTENEDOR a mano." >&2
    fi
    exit 1
}

# levantar_y_comprobar VERSION COMMIT: levanta la imagen ya construida y exige healthy y
# /api/version con esa versión. Cualquier fallo, también el del propio `up -d`, vuelve a :anterior.
levantar_y_comprobar() {
    local version="$1" commit="$2" esperado obtenido
    info "Levantando $SERVICIO"
    JGAMEDATABASE_VERSION="$version" JGAMEDATABASE_COMMIT="$commit" \
        docker compose -f "$COMPOSE_FILE" up -d --no-build "$SERVICIO" \
        || falla_tras_levantar "docker compose up -d falló"
    info "Esperando a healthy (máximo ${ESPERA_SALUD_S}s)"
    esperar_salud || falla_tras_levantar "el contenedor no llegó a healthy"
    esperado="ok ${ESPERADO_FORZADO:-$version} $commit"
    obtenido="$(api_version)" || falla_tras_levantar "no se pudo consultar /api/version"
    [[ "$obtenido" == "$esperado" ]] || falla_tras_levantar "/api/version devolvió «$obtenido», se esperaba «$esperado»"
    info "/api/version correcto: $obtenido"
}

main() {
    DRY_RUN=0
    local nivel=patch
    while (( $# )); do
        case "$1" in
            --dry-run) DRY_RUN=1 ;;
            --menor) nivel=menor ;;
            --mayor) nivel=mayor ;;
            -h|--help) sed -n '2,17p' "${BASH_SOURCE[0]}"; exit 0 ;;
            *) falla "argumento desconocido: $1" ;;
        esac
        shift
    done

    cd "$(dirname "${BASH_SOURCE[0]}")/.."
    [[ "$DRY_RUN" == 1 ]] && info "DRY-RUN: no se despliega ni se publica nada"

    info "Comprobando el repositorio"
    git fetch --quiet --tags origin
    local rama; rama="$(rama_principal)"
    [[ -n "$rama" ]] || falla "no se sabe la rama principal (git remote set-head origin -a)"
    [[ "$(git rev-parse --abbrev-ref HEAD)" == "$rama" ]] || exigir "hay que estar en $rama (estás en $(git rev-parse --abbrev-ref HEAD))"
    [[ -z "$(git status --porcelain)" ]] || exigir "el árbol de trabajo no está limpio"
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse "origin/$rama")" ]] || exigir "HEAD no coincide con origin/$rama (haz pull o push)"

    local commit version anterior
    commit="$(git rev-parse --short=7 HEAD)"
    # shellcheck disable=SC2046
    version="$(siguiente_version "$nivel" $(git tag -l 'v*'))"
    anterior="$(git describe --tags --abbrev=0 --match 'v*' HEAD 2>/dev/null || true)"
    [[ -n "$anterior" ]] || falla "no hay ningún tag vX.Y.Z anterior alcanzable desde HEAD"
    info "Versión nueva: $version  (commit $commit, anterior $anterior)"

    if [[ "$DRY_RUN" == 1 ]]; then
        info "Se ejecutarían: gradle test, docker tag $IMAGEN:local $IMAGEN:anterior,"
        info "JGAMEDATABASE_VERSION=$version JGAMEDATABASE_COMMIT=$commit docker compose build --pull + up -d $SERVICIO,"
        info "comprobación de healthy y /api/version, tag $version y release (notas desde $anterior)"
        exit 0
    fi

    info "Pasando los tests (Gradle en el JDK de docker/Dockerfile)"
    pasar_tests

    if docker image inspect "$IMAGEN:local" >/dev/null 2>&1; then
        docker tag "$IMAGEN:local" "$IMAGEN:anterior"
        info "Imagen actual guardada como $IMAGEN:anterior"
    fi

    info "Construyendo $SERVICIO como $version"
    JGAMEDATABASE_VERSION="$version" JGAMEDATABASE_COMMIT="$commit" \
        docker compose -f "$COMPOSE_FILE" build --pull "$SERVICIO"
    levantar_y_comprobar "$version" "$commit"

    info "Etiquetando y publicando la release"
    git tag -a "$version" -m "Despliegue $version" HEAD
    git push origin "$version"
    gh release create "$version" --generate-notes --notes-start-tag "$anterior" --title "$version" --verify-tag
    info "Hecho: $version en producción"
}

# Con `source` solo se cargan las funciones (así las prueban los tests).
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi
