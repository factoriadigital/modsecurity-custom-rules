#!/bin/bash
# Comprobación de coherencia antes de publicar el vendor FACTORIADIGITAL de ModSecurity.
# Cada noche el upcp de los cPanel baja FACTORIADIGITAL.zip y meta_FACTORIADIGITAL.yaml
# de main y los aplica sin más comprobación: esto falla antes de fusionar si no cuadran.
#
# Uso: scripts/comprobar-coherencia.sh [DIRECTORIO_DEL_REPO]
#   (por defecto, la raíz del repo donde está este script). Sin red, no escribe en el repo.
# Salida: una línea "OK: ..." por comprobación superada, "ERROR: ..." por cada fallo,
#         "AVISO: ..." (no falla) y al final "FIN: N errores". Código 0 solo si N = 0.
#
# Todo lo que se lee del repo (yaml, zip, .conf) es dato: nunca se evalúa ni se ejecuta.

main() {
  export LC_ALL=C
  local repo
  repo="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
  local zip="$repo/FACTORIADIGITAL.zip"
  local yaml="$repo/meta_FACTORIADIGITAL.yaml"
  local confdir="$repo/FACTORIADIGITAL"
  local url_esperada='https://raw.githubusercontent.com/factoriadigital/modsecurity-custom-rules/refs/heads/main/FACTORIADIGITAL.zip'

  local errores=0 antes
  err() { echo "ERROR: $*"; errores=$((errores + 1)); }
  ok() { echo "OK: $*"; }
  aviso() { echo "AVISO: $*"; }
  inicio() { antes=$errores; }
  fin() { [ "$errores" -eq "$antes" ] && ok "$1"; return 0; }

  local tmp
  tmp="$(mktemp -d)" || { echo "ERROR: no se pudo crear un directorio temporal"; echo "FIN: 1 errores"; return 1; }
  trap 'rm -rf "$tmp"' EXIT

  # ---------- (a) MD5 y SHA512 del zip contra TODAS las entradas del yaml ----------
  # ---------- (b) mismo distribution y url en todas; url esperada ----------
  # Parseo del yaml: una clave de primer nivel por versión de cPanel (2.9.7:, ...);
  # termina en "attributes:" u otra clave que no sea de versión.
  local zip_ok=1 md5_zip="" sha_zip=""
  if [ ! -f "$zip" ]; then
    zip_ok=0
    inicio; err "[a] no existe FACTORIADIGITAL.zip"
  elif ! unzip -tqq "$zip" >/dev/null 2>&1; then
    zip_ok=0
    err "[a] FACTORIADIGITAL.zip no es un zip válido (unzip -t falla)"
  fi

  if [ -f "$zip" ]; then
    md5_zip="$(md5sum "$zip" | awk '{print $1}')"
    sha_zip="$(sha512sum "$zip" | awk '{print $1}')"
  fi

  if [ ! -f "$yaml" ]; then
    err "[a] no existe meta_FACTORIADIGITAL.yaml"
  else
    awk '
      { sub(/\r$/, "") }
      /^[0-9][0-9.]*:[ \t]*$/ { v = $0; sub(/:.*/, "", v); print "V\t" v; next }
      /^[^ \t#]/ { v = ""; next }
      v != "" && /^[ \t]+[A-Za-z0-9_]+:/ {
        k = $0; sub(/^[ \t]+/, "", k); val = k
        sub(/:.*/, "", k); sub(/^[^:]*:[ \t]*/, "", val)
        sub(/[ \t]+$/, "", val)
        if (val ~ /^".*"$/ || val ~ /^'"'"'.*'"'"'$/) val = substr(val, 2, length(val) - 2)
        print "F\t" v "\t" k "\t" val
      }
    ' "$yaml" > "$tmp/yaml.tsv"

    local versiones
    versiones="$(awk -F'\t' '$1 == "V" {print $2}' "$tmp/yaml.tsv")"
    inicio
    if [ -z "$versiones" ]; then
      err "[a] el yaml no tiene ninguna entrada de versión de cPanel"
    else
      local n_ver ver md5y shay dist url
      n_ver="$(printf '%s\n' "$versiones" | wc -l)"
      if [ "$(printf '%s\n' "$versiones" | sort | uniq -d | wc -l)" -ne 0 ]; then
        err "[a] versiones repetidas en el yaml: $(printf '%s\n' "$versiones" | sort | uniq -d | tr '\n' ' ')"
      fi
      campo() { awk -F'\t' -v v="$1" -v k="$2" '$1 == "F" && $2 == v && $3 == k {print $4; exit}' "$tmp/yaml.tsv"; }
      local a_inicio=$errores
      while IFS= read -r ver; do
        md5y="$(campo "$ver" MD5 | tr 'A-F' 'a-f')"
        shay="$(campo "$ver" SHA512 | tr 'A-F' 'a-f')"
        if [ -z "$md5y" ]; then err "[a] $ver: falta MD5"
        elif [ "$zip_ok" -eq 1 ] && [ "$md5y" != "$md5_zip" ]; then err "[a] $ver: MD5 del yaml ($md5y) no coincide con el del zip ($md5_zip)"; fi
        if [ -z "$shay" ]; then err "[a] $ver: falta SHA512"
        elif [ "$zip_ok" -eq 1 ] && [ "$shay" != "$sha_zip" ]; then err "[a] $ver: SHA512 del yaml no coincide con el del zip"; fi
      done <<< "$versiones"
      if [ "$zip_ok" -eq 1 ] && [ "$errores" -eq "$a_inicio" ]; then
        ok "[a] MD5 y SHA512 del zip coinciden con las $n_ver entradas del yaml"
      fi

      # (b)
      local b_inicio=$errores dist_ref="" url_ref="" primera=1
      while IFS= read -r ver; do
        dist="$(campo "$ver" distribution)"
        url="$(campo "$ver" url)"
        if [ -z "$dist" ]; then err "[b] $ver: falta distribution"; fi
        if [ -z "$url" ]; then err "[b] $ver: falta url"; fi
        if [ "$primera" -eq 1 ]; then dist_ref="$dist"; url_ref="$url"; primera=0; fi
        if [ -n "$dist" ] && [ "$dist" != "$dist_ref" ]; then err "[b] $ver: distribution '$dist' distinto del de la primera entrada '$dist_ref'"; fi
        if [ -n "$url" ] && [ "$url" != "$url_ref" ]; then err "[b] $ver: url distinta de la de la primera entrada"; fi
        if [ -n "$dist" ] && ! [[ "$dist" =~ ^FACTORIADIGITAL-[0-9]+$ ]]; then err "[b] $ver: distribution '$dist' no tiene el formato FACTORIADIGITAL-N"; fi
        if [ -n "$url" ] && [ "$url" != "$url_esperada" ]; then err "[b] $ver: url '$url' no es la esperada ($url_esperada)"; fi
      done <<< "$versiones"
      if [ "$errores" -eq "$b_inicio" ]; then
        ok "[b] las $n_ver entradas tienen el mismo distribution ($dist_ref) y la url esperada"
      fi
    fi
  fi

  # ---------- (c) el zip es idéntico, byte a byte, a FACTORIADIGITAL/*.conf ----------
  inicio
  if [ "$zip_ok" -ne 1 ]; then
    err "[c] no se puede comparar: el zip falta o no es válido"
  elif [ ! -d "$confdir" ]; then
    err "[c] no existe la carpeta FACTORIADIGITAL/"
  else
    # Rutas peligrosas (absolutas o con ..) antes de extraer nada.
    if unzip -Z1 "$zip" | grep -qE '(^/|(^|/)\.\.(/|$)|\\)'; then
      err "[c] el zip contiene rutas absolutas, con '..' o con '\\'"
    else
      mkdir "$tmp/zip"
      unzip -qq -o "$zip" -d "$tmp/zip" >/dev/null 2>&1 || err "[c] no se pudo extraer el zip"
      # Lista de ficheros (no directorios) del zip, tal como los ve el cPanel.
      unzip -Z1 "$zip" | grep -v '/$' | sort > "$tmp/lista_zip.txt"
      ( cd "$confdir" && ls -1 | grep -E '\.conf$' | sed 's|^|FACTORIADIGITAL/|' | sort ) > "$tmp/lista_repo.txt"
      local f
      while IFS= read -r f; do
        err "[c] el zip tiene un fichero que no está en FACTORIADIGITAL/*.conf del repo: $f"
      done < <(comm -23 "$tmp/lista_zip.txt" "$tmp/lista_repo.txt")
      while IFS= read -r f; do
        err "[c] falta en el zip un fichero de FACTORIADIGITAL/*.conf del repo: $f"
      done < <(comm -13 "$tmp/lista_zip.txt" "$tmp/lista_repo.txt")
      while IFS= read -r f; do
        if [ ! -f "$tmp/zip/$f" ]; then
          err "[c] $f figura en el zip pero no se pudo extraer como fichero normal"
        elif ! cmp -s "$tmp/zip/$f" "$repo/$f"; then
          local pista=""
          if grep -q $'\r' "$repo/$f"; then pista=" (el fichero del repo contiene CR/CRLF)"; fi
          err "[c] $f difiere entre el zip y el repo$pista"
        fi
      done < <(comm -12 "$tmp/lista_zip.txt" "$tmp/lista_repo.txt")
      [ -s "$tmp/lista_repo.txt" ] || err "[c] no hay ningún FACTORIADIGITAL/*.conf en el repo"
    fi
  fi
  if [ "$errores" -eq "$antes" ]; then ok "[c] el zip es idéntico byte a byte a FACTORIADIGITAL/*.conf ($(wc -l < "$tmp/lista_repo.txt") ficheros)"; fi

  # ---------- (d) id:NNNNNNN únicos y bien formados ----------
  inicio
  local confs=()
  if [ -d "$confdir" ]; then
    while IFS= read -r f; do confs+=("$f"); done < <(find "$confdir" -maxdepth 1 -type f -name '*.conf' | sort)
  fi
  : > "$tmp/ids.txt"; : > "$tmp/ids_ok.txt"
  local c
  for c in "${confs[@]}"; do
    # Se ignoran las líneas de comentario; id:NNN o id:'NNN' como acción (no dentro de otra palabra).
    awk -v F="$(basename "$c")" '
      { sub(/\r$/, "") }
      /^[ \t]*#/ { next }
      {
        line = $0
        while (match(line, /(^|[^A-Za-z0-9_])id:[^,"\047 \t\\]*/)) {
          tok = substr(line, RSTART, RLENGTH)
          sub(/^[^i]*id:/, "", tok)
          print F "\t" NR "\t" tok
          line = substr(line, RSTART + RLENGTH)
        }
      }
    ' "$c" >> "$tmp/ids.txt"
  done
  local fichero linea tok
  while IFS=$'\t' read -r fichero linea tok; do
    tok="${tok#\'}"; tok="${tok%\'}"
    if ! [[ "$tok" =~ ^[0-9]+$ ]]; then
      err "[d] $fichero:$linea: id mal formado ('id:$tok'), debe llevar solo dígitos"
    else
      printf '%s\t%s\t%s\n' "$((10#$tok))" "$fichero" "$linea" >> "$tmp/ids_ok.txt"
    fi
  done < "$tmp/ids.txt"
  if [ -s "$tmp/ids_ok.txt" ]; then
    local dup
    while IFS= read -r dup; do
      err "[d] id:$dup repetido en: $(awk -F'\t' -v d="$dup" '$1 == d {printf "%s:%s ", $2, $3}' "$tmp/ids_ok.txt")"
    done < <(cut -f1 "$tmp/ids_ok.txt" | sort -n | uniq -d)
    # Huecos: dentro de cada bloque (ids a menos de 100 de distancia entre sí) avisa de los que faltan.
    cut -f1 "$tmp/ids_ok.txt" | sort -nu | awk '
      function vuelca() { if (huecos != "") print "AVISO: [d] huecos en la secuencia de ids del bloque " ini "-" prev ": faltan" huecos }
      NR == 1 { ini = $1; prev = $1; huecos = ""; next }
      {
        if ($1 - prev >= 100) { vuelca(); ini = $1; huecos = "" }
        else if ($1 - prev > 1) {
          a = prev + 1; b = $1 - 1
          huecos = huecos " " (a == b ? a : a "-" b)
        }
        prev = $1
      }
      END { vuelca() }
    '
  elif [ "${#confs[@]}" -gt 0 ]; then
    err "[d] no se encontró ningún id:NNNNNNN en los .conf"
  fi
  if [ "$errores" -eq "$antes" ]; then ok "[d] $(wc -l < "$tmp/ids_ok.txt") ids únicos y bien formados en ${#confs[@]} ficheros"; fi

  # ---------- (e) .conf no vacío, termina en salto de línea, sin NUL ----------
  inicio
  if [ "${#confs[@]}" -eq 0 ]; then
    err "[e] no hay ningún FACTORIADIGITAL/*.conf"
  fi
  local ultimo
  for c in "${confs[@]}"; do
    f="FACTORIADIGITAL/$(basename "$c")"
    if [ ! -s "$c" ]; then
      err "[e] $f está vacío"
      continue
    fi
    ultimo="$(tail -c 1 "$c" | od -An -tx1 | tr -d ' \n')"
    if [ "$ultimo" != "0a" ]; then aviso "[e] $f no termina en salto de línea"; fi
    if [ "$(tr -d '\000' < "$c" | wc -c)" -ne "$(wc -c < "$c")" ]; then err "[e] $f contiene caracteres NUL"; fi
  done
  if [ "$errores" -eq "$antes" ]; then ok "[e] ${#confs[@]} ficheros .conf no vacíos y sin NUL"; fi

  echo "FIN: $errores errores"
  [ "$errores" -eq 0 ]
}

main "$@"; exit
