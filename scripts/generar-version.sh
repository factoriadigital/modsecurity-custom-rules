#!/bin/bash
# Genera una versión nueva del vendor FACTORIADIGITAL de ModSecurity: reconstruye FACTORIADIGITAL.zip desde
# FACTORIADIGITAL/*.conf y actualiza MD5, SHA512 y distribution de TODAS las entradas de meta_FACTORIADIGITAL.yaml
# (la url no se toca). Sin red. Solo lectura salvo la salida (el zip y el yaml, y solo con --aplicar).
#
# Uso: scripts/generar-version.sh --version N [--aplicar] [DIRECTORIO_DEL_REPO]
#   Sin --aplicar solo enseña qué cambiaría (distribution, MD5, SHA512, diff del yaml) y no escribe nada en el repo.
#   N tiene que ser mayor que la distribution actual del yaml: lo ya publicado no retrocede.
#   El zip sale igual si los .conf son iguales (orden fijo, fecha fija, sin metadatos variables).
#   Antes de dar nada por bueno, el resultado se comprueba con comprobar-coherencia.sh sobre una copia temporal.
# Salida: líneas "OK:", "ERROR:" y al final "FIN: ..."; código 0 solo si todo va bien.
#
# Todo lo que se lee del repo (yaml, .conf) es dato: nunca se evalúa ni se ejecuta.

main() {
  export LC_ALL=C TZ=UTC
  local aqui version="" aplicar=0 repo=""
  aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

  while [ $# -gt 0 ]; do
    case "$1" in
      --version) [ $# -ge 2 ] || { echo "ERROR: --version necesita un número"; return 2; }; version="$2"; shift 2 ;;
      --aplicar) aplicar=1; shift ;;
      -h|--help) sed -n '2,12p' "${BASH_SOURCE[0]}"; return 0 ;;
      -*) echo "ERROR: opción desconocida: $1"; return 2 ;;
      *) [ -z "$repo" ] || { echo "ERROR: más de un directorio"; return 2; }; repo="$1"; shift ;;
    esac
  done
  [ -n "$repo" ] || repo="$(cd "$aqui/.." && pwd)"
  case "$version" in ''|*[!0-9]*) echo "ERROR: --version N con N entero positivo (recibido: '$version')"; return 2 ;; esac
  version=$((10#$version))
  [ "$version" -ge 1 ] || { echo "ERROR: --version tiene que ser >= 1"; return 2; }

  local c
  for c in unzip zip md5sum sha512sum awk sed diff cmp mktemp; do
    command -v "$c" >/dev/null 2>&1 || { echo "ERROR: falta el comando $c"; return 1; }
  done

  local yaml="$repo/meta_FACTORIADIGITAL.yaml" confdir="$repo/FACTORIADIGITAL" zip="$repo/FACTORIADIGITAL.zip"
  [ -f "$yaml" ] && [ ! -L "$yaml" ] || { echo "ERROR: no existe meta_FACTORIADIGITAL.yaml en $repo (o es un enlace simbólico)"; return 1; }
  [ -d "$confdir" ] || { echo "ERROR: no existe la carpeta FACTORIADIGITAL/ en $repo"; return 1; }
  if grep -q $'\r' "$yaml"; then echo "ERROR: el yaml tiene retornos de carro (CR); no se toca"; return 1; fi

  tmp="$(mktemp -d)" || { echo "ERROR: no se pudo crear un directorio temporal"; return 1; }
  trap 'if [ -n "${tmp:-}" ]; then rm -rf "$tmp"; fi' EXIT

  # Ficheros .conf normales (no enlaces), orden fijo.
  local confs=() f
  while IFS= read -r f; do confs+=("$f"); done < <(find "$confdir" -maxdepth 1 -type f -name '*.conf' | sort)
  [ "${#confs[@]}" -gt 0 ] || { echo "ERROR: FACTORIADIGITAL/ no tiene ningún .conf"; return 1; }
  for f in "${confs[@]}"; do
    [ -s "$f" ] || { echo "ERROR: $(basename "$f") está vacío"; return 1; }
    if grep -q $'\r' "$f"; then
      echo "ERROR: $(basename "$f") tiene retornos de carro (CR): checkout de Windows con autocrlf; generar la versión en Linux o con core.autocrlf=false"; return 1
    fi
  done

  # distribution actual: todas las líneas con la forma esperada y la mayor es la vigente.
  local n_dist n_ok dist_actual
  n_dist="$(grep -cE '^  distribution:' "$yaml")"
  n_ok="$(grep -cE '^  distribution:[ ]+FACTORIADIGITAL-[0-9]+[ ]*$' "$yaml")"
  [ "$n_dist" -gt 0 ] && [ "$n_dist" -eq "$n_ok" ] || { echo "ERROR: distribution con forma inesperada en el yaml ($n_ok de $n_dist válidas)"; return 1; }
  dist_actual="$(grep -E '^  distribution:' "$yaml" | sed -E 's/^.*FACTORIADIGITAL-([0-9]+).*$/\1/' | awk '{ if ($1 + 0 > m) m = $1 + 0 } END { print m }')"
  if [ "$version" -le "$dist_actual" ]; then
    echo "ERROR: la versión $version no es mayor que la actual (FACTORIADIGITAL-$dist_actual): lo publicado no retrocede"; return 1
  fi

  # Entradas de versión de cPanel: cada una con sus tres campos.
  local n_ver n_md5 n_sha
  n_ver="$(grep -cE '^[0-9][0-9.]*:[ ]*$' "$yaml")"
  n_md5="$(grep -cE '^  MD5:[ ]+[^ ]' "$yaml")"
  n_sha="$(grep -cE '^  SHA512:[ ]+[^ ]' "$yaml")"
  if [ "$n_ver" -eq 0 ] || [ "$n_ver" -ne "$n_md5" ] || [ "$n_ver" -ne "$n_sha" ] || [ "$n_ver" -ne "$n_dist" ]; then
    echo "ERROR: el yaml no cuadra: $n_ver versiones, $n_md5 MD5, $n_sha SHA512, $n_dist distribution"; return 1
  fi

  # Zip reproducible en una copia temporal: carpeta + .conf en orden fijo, fecha fija, sin atributos extra (-X).
  mkdir -p "$tmp/nuevo/FACTORIADIGITAL"
  for f in "${confs[@]}"; do cp "$f" "$tmp/nuevo/FACTORIADIGITAL/"; done
  chmod 755 "$tmp/nuevo/FACTORIADIGITAL"; chmod 644 "$tmp/nuevo/FACTORIADIGITAL/"*.conf
  touch -d '2000-01-01 00:00:00' "$tmp/nuevo/FACTORIADIGITAL" "$tmp/nuevo/FACTORIADIGITAL/"*.conf
  local lista=(FACTORIADIGITAL)
  for f in "${confs[@]}"; do lista+=("FACTORIADIGITAL/$(basename "$f")"); done
  ( cd "$tmp/nuevo" && zip -X -nw -q FACTORIADIGITAL.zip "${lista[@]}" ) || { echo "ERROR: zip falló"; return 1; }
  unzip -tqq "$tmp/nuevo/FACTORIADIGITAL.zip" >/dev/null 2>&1 || { echo "ERROR: el zip generado no es válido"; return 1; }

  local md5 sha
  md5="$(md5sum "$tmp/nuevo/FACTORIADIGITAL.zip" | awk '{print $1}')"
  sha="$(sha512sum "$tmp/nuevo/FACTORIADIGITAL.zip" | awk '{print $1}')"

  # Yaml nuevo: solo MD5, SHA512 y distribution de cada versión; url y attributes intactos.
  sed -E \
    -e "s/^(  MD5:[ ]+).*\$/\1$md5/" \
    -e "s/^(  SHA512:[ ]+).*\$/\1$sha/" \
    -e "s/^(  distribution:[ ]+).*\$/\1FACTORIADIGITAL-$version/" \
    "$yaml" > "$tmp/nuevo/meta_FACTORIADIGITAL.yaml"

  # Comprobación del resultado con la comprobación de coherencia, sobre la copia temporal.
  local coh="$aqui/comprobar-coherencia.sh"
  if [ -f "$coh" ]; then
    if ! bash "$coh" "$tmp/nuevo" > "$tmp/coherencia.txt" 2>&1; then
      echo "ERROR: el resultado no pasa comprobar-coherencia.sh; no se escribe nada:"; sed 's/^/    | /' "$tmp/coherencia.txt"; return 1
    fi
    echo "OK: el resultado pasa comprobar-coherencia.sh"
  else
    if [ "$aplicar" -eq 1 ]; then echo "ERROR: no existe comprobar-coherencia.sh junto a este script; con --aplicar no se escribe sin comprobar"; return 1; fi
    echo "AVISO: no existe comprobar-coherencia.sh junto a este script; no se comprobó el resultado"
  fi

  echo "distribution: FACTORIADIGITAL-$dist_actual -> FACTORIADIGITAL-$version ($n_ver entradas del yaml)"
  echo "MD5:    $md5"
  echo "SHA512: $sha"
  if [ -f "$zip" ] && cmp -s "$zip" "$tmp/nuevo/FACTORIADIGITAL.zip"; then echo "zip: idéntico al actual"; else echo "zip: cambia (${#confs[@]} ficheros .conf)"; fi
  diff "$yaml" "$tmp/nuevo/meta_FACTORIADIGITAL.yaml" | sed -n '1,12p'

  if [ "$aplicar" -ne 1 ]; then
    echo "FIN: simulación (sin --aplicar no se ha escrito nada)"
    return 0
  fi

  # Escritura: cada fichero por un temporal en la misma carpeta y mv (el cambio del fichero es atómico).
  local tz ty
  tz="$(mktemp "$repo/.FACTORIADIGITAL.zip.XXXXXX")" && cp "$tmp/nuevo/FACTORIADIGITAL.zip" "$tz" && mv -f "$tz" "$zip" \
    || { rm -f "${tz:-}"; echo "ERROR: no se pudo escribir el zip"; return 1; }
  ty="$(mktemp "$repo/.meta.XXXXXX")" && cp "$tmp/nuevo/meta_FACTORIADIGITAL.yaml" "$ty" && mv -f "$ty" "$yaml" \
    || { rm -f "${ty:-}"; echo "ERROR: no se pudo escribir el yaml (el zip ya está escrito; repetir el script)"; return 1; }
  echo "FIN: aplicado FACTORIADIGITAL-$version"
}

main "$@"; exit
