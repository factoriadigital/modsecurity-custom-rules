#!/bin/bash
# Comprobación de coherencia antes de publicar el vendor FACTORIADIGITAL de ModSecurity.
# Cada noche el upcp de los cPanel baja FACTORIADIGITAL.zip y meta_FACTORIADIGITAL.yaml
# de main y los aplica sin más comprobación: esto falla antes de fusionar si no cuadran.
#
# Uso: scripts/comprobar-coherencia.sh [DIRECTORIO_DEL_REPO]
#   (por defecto, la raíz del repo donde está este script). Sin red, no escribe en el repo.
#   Desde la CI de un PR se lanza el script de main sobre el árbol del PR:
#   bash .main/scripts/comprobar-coherencia.sh "$GITHUB_WORKSPACE"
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

  local tmp
  tmp="$(mktemp -d)" || { echo "ERROR: no se pudo crear un directorio temporal"; echo "FIN: 1 errores"; return 1; }
  trap 'rm -rf "$tmp"' EXIT

  local f c tipo n_lin msg cont
  local dist_ref="" md5_zip="" sha_zip=""

  # Lista ÚNICA de los .conf del repo (ficheros normales, no enlaces): la usan [c], [d] y [e].
  local confs=()
  if [ -d "$confdir" ]; then
    while IFS= read -r f; do confs+=("$f"); done < <(find "$confdir" -maxdepth 1 -type f -name '*.conf' | sort)
  fi

  # ---------- (a) MD5 y SHA512 del zip contra TODAS las entradas del yaml ----------
  # ---------- (b) mismo distribution y url en todas; url esperada ----------
  # El yaml se valida línea a línea contra una lista cerrada de formas válidas; cualquier otra
  # forma es un error (nada se salta sin avisar). Formas válidas:
  #   ---  |  línea vacía  |  comentario  |  2.9.7:  (versión de cPanel, sin comillas ni nada detrás)
  #   dentro de una versión: "  MD5|SHA512|distribution|url: valor" (sin repetir clave)
  #   attributes:  y, dentro, "  clave: valor"
  local zip_ok=1
  inicio
  if [ ! -f "$zip" ] || [ -L "$zip" ]; then
    zip_ok=0
    err "[a] no existe FACTORIADIGITAL.zip (o es un enlace simbólico)"
  elif ! unzip -tqq "$zip" >/dev/null 2>&1; then
    zip_ok=0
    err "[a] FACTORIADIGITAL.zip no es un zip válido (unzip -t falla)"
  fi

  if [ "$zip_ok" -eq 1 ]; then
    md5_zip="$(md5sum "$zip" | awk '{print $1}')"
    sha_zip="$(sha512sum "$zip" | awk '{print $1}')"
  fi

  if [ ! -f "$yaml" ] || [ -L "$yaml" ]; then
    err "[a] no existe meta_FACTORIADIGITAL.yaml (o es un enlace simbólico)"
  else
    awk '
      function malo(m) { print "E\t" NR "\t" m "\t" $0 }
      { sub(/\r$/, "") }
      /[[:cntrl:]]/ { malo("carácter de control (tabulador, CR suelto…) en el yaml"); next }
      /^---[ ]*$/ { v = ""; attr = 0; next }
      /^[ ]*$/ { next }
      /^[ ]*#/ { next }
      /^[0-9][0-9.]*:[ ]*$/ { v = $0; sub(/:.*/, "", v); attr = 0; print "V\t" v; next }
      /^attributes:[ ]*$/ { v = ""; attr = 1; next }
      attr && /^  [A-Za-z0-9_]+:[ ]+[^ ]/ { next }
      v != "" && /^  (MD5|SHA512|distribution|url):[ ]+[^ ]/ {
        k = $0; sub(/^  /, "", k); val = k
        sub(/:.*/, "", k); sub(/^[^:]*:[ ]+/, "", val)
        sub(/[ ]+$/, "", val)
        if (val ~ /^(\*|&|\{|\[|\||>|!|%|@|`)/) { malo("valor con una forma no admitida (alias, estilo en línea, etc.)"); next }
        if (val ~ /^".*"$/ || val ~ /^\047.*\047$/) val = substr(val, 2, length(val) - 2)
        if ((v SUBSEP k) in visto) { malo("clave " k " repetida dentro de la versión " v); next }
        visto[v SUBSEP k] = 1
        print "F\t" v "\t" k "\t" val
        next
      }
      { malo("forma no admitida (solo valen: ---, vacía, comentario, versión sin comillas ni nada detrás, campos MD5/SHA512/distribution/url con 2 espacios, attributes: y sus campos)") }
    ' "$yaml" > "$tmp/yaml.tsv"


    while IFS=$'\t' read -r tipo n_lin msg cont; do
      [ "$tipo" = E ] && err "[a] yaml línea $n_lin: $msg: '$cont'"
    done < "$tmp/yaml.tsv"

    local versiones
    versiones="$(awk -F'\t' '$1 == "V" {print $2}' "$tmp/yaml.tsv")"
    if [ -z "$versiones" ]; then
      err "[a] el yaml no tiene ninguna entrada de versión de cPanel"
    else
      local n_ver ver md5y shay dist url
      n_ver="$(printf '%s\n' "$versiones" | wc -l)"
      if [ "$(printf '%s\n' "$versiones" | sort | uniq -d | wc -l)" -ne 0 ]; then
        err "[a] versiones repetidas en el yaml: $(printf '%s\n' "$versiones" | sort | uniq -d | tr '\n' ' ')"
      fi
      campo() { awk -F'\t' -v v="$1" -v k="$2" '$1 == "F" && $2 == v && $3 == k {print $4; exit}' "$tmp/yaml.tsv"; }
      while IFS= read -r ver; do
        md5y="$(campo "$ver" MD5 | tr 'A-F' 'a-f')"
        shay="$(campo "$ver" SHA512 | tr 'A-F' 'a-f')"
        if [ -z "$md5y" ]; then err "[a] $ver: falta MD5"
        elif [ "$zip_ok" -eq 1 ] && [ "$md5y" != "$md5_zip" ]; then err "[a] $ver: MD5 del yaml ($md5y) no coincide con el del zip ($md5_zip)"; fi
        if [ -z "$shay" ]; then err "[a] $ver: falta SHA512"
        elif [ "$zip_ok" -eq 1 ] && [ "$shay" != "$sha_zip" ]; then err "[a] $ver: SHA512 del yaml no coincide con el del zip"; fi
      done <<< "$(printf '%s\n' "$versiones" | sort -u)"
      if [ "$zip_ok" -eq 1 ] && [ "$errores" -eq "$antes" ]; then
        ok "[a] MD5 y SHA512 del zip coinciden con las $n_ver entradas del yaml"
      fi

      # (b)
      local b_inicio=$errores primera=1 url_ref=""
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
      done <<< "$(printf '%s\n' "$versiones" | sort -u)"
      if [ "$errores" -eq "$b_inicio" ]; then
        ok "[b] las $n_ver entradas tienen el mismo distribution ($dist_ref) y la url esperada"
      fi
    fi
  fi

  # ---------- (c) el zip es idéntico, byte a byte, a FACTORIADIGITAL/*.conf ----------
  # Solo entran ficheros normales y carpetas: ni enlaces simbólicos ni otros tipos, ni en el zip
  # ni en el repo (en el repo, además, modo git 100644 si hay .git).
  inicio
  if [ "$zip_ok" -ne 1 ]; then
    err "[c] no se puede comparar: el zip falta o no es válido"
  elif [ ! -d "$confdir" ]; then
    err "[c] no existe la carpeta FACTORIADIGITAL/"
  else
    # Repo: nada en FACTORIADIGITAL/ que no sea fichero normal (enlace, carpeta...).
    while IFS= read -r f; do
      err "[c] FACTORIADIGITAL/$(basename "$f") no es un fichero normal (enlace simbólico, carpeta u otro tipo)"
    done < <(find "$confdir" -mindepth 1 -maxdepth 1 ! -type f | sort)

    # Repo: modo git 100644 (un 120000 es un enlace simbólico; un 100755, un ejecutable).
    if [ -e "$repo/.git" ] && command -v git >/dev/null 2>&1; then
      local indice meta ruta modo
      if indice="$(git -C "$repo" ls-files -s -- FACTORIADIGITAL 2>/dev/null)"; then
        while IFS=$'\t' read -r meta ruta; do
          [ -n "$meta" ] || continue
          modo="${meta%% *}"
          [ "$modo" = "100644" ] || err "[c] $ruta tiene modo git $modo, debe ser 100644 (fichero normal sin permiso de ejecución)"
        done <<< "$indice"
      else
        aviso "[c] no se pudo leer el índice de git: no se comprueba el modo de los ficheros"
      fi
    fi

    # Rutas peligrosas (absolutas o con ..) antes de extraer nada.
    unzip -Z1 "$zip" > "$tmp/nombres_zip.txt" 2>/dev/null
    if grep -qE '(^/|(^|/)\.\.(/|$)|\\)' "$tmp/nombres_zip.txt"; then
      err "[c] el zip contiene rutas absolutas, con '..' o con '\\'"
    else
      # Entradas repetidas (mensaje propio) y carpetas de más (aviso).
      while IFS= read -r f; do
        err "[c] entrada repetida en el zip: $f"
      done < <(sort "$tmp/nombres_zip.txt" | uniq -d)
      while IFS= read -r f; do
        aviso "[c] el zip tiene una carpeta de más: $f"
      done < <(grep '/$' "$tmp/nombres_zip.txt" | sort -u | grep -vx 'FACTORIADIGITAL/')

      # Lista de ficheros (no carpetas) del zip y del repo (la misma lista de [d] y [e]).
      grep -v '/$' "$tmp/nombres_zip.txt" | sort -u > "$tmp/lista_zip.txt"
      for c in "${confs[@]}"; do echo "FACTORIADIGITAL/$(basename "$c")"; done | sort > "$tmp/lista_repo.txt"
      while IFS= read -r f; do
        err "[c] el zip tiene un fichero que no está en FACTORIADIGITAL/*.conf del repo: $f"
      done < <(comm -23 "$tmp/lista_zip.txt" "$tmp/lista_repo.txt")
      while IFS= read -r f; do
        err "[c] falta en el zip un fichero de FACTORIADIGITAL/*.conf del repo: $f"
      done < <(comm -13 "$tmp/lista_zip.txt" "$tmp/lista_repo.txt")
      [ -s "$tmp/lista_repo.txt" ] || err "[c] no hay ningún FACTORIADIGITAL/*.conf en el repo"

      # Tipo de cada entrada del zip (primer carácter del modo: - fichero, d carpeta).
      # Cualquier otro (l enlace simbólico, etc.) → error, y no se extrae nada.
      local tipos_ok=1 raro
      while IFS= read -r raro; do
        tipos_ok=0
        err "[c] el zip tiene una entrada que no es fichero normal ni carpeta (enlace simbólico u otro tipo): $raro"
      done < <(unzip -Z "$zip" 2>/dev/null | grep -E '^[-dlcbps?][-rwxsStTa]+ ' | grep -vE '^[-d]' || true)

      if [ "$tipos_ok" -eq 1 ]; then
        mkdir "$tmp/zip"
        if ! unzip -qq -o "$zip" -d "$tmp/zip" >/dev/null 2>&1; then
          err "[c] no se pudo extraer el zip"
        else
          # Segunda red: tras extraer, nada que no sea fichero normal o carpeta.
          while IFS= read -r f; do
            err "[c] al extraer el zip aparece algo que no es fichero normal ni carpeta: ${f#"$tmp/zip/"}"
          done < <(find "$tmp/zip" ! -type f ! -type d | sort)
          while IFS= read -r f; do
            if [ ! -f "$tmp/zip/$f" ] || [ -L "$tmp/zip/$f" ]; then
              err "[c] $f figura en el zip pero no se pudo extraer como fichero normal"
            elif [ ! -f "$repo/$f" ] || [ -L "$repo/$f" ]; then
              err "[c] $f no es un fichero normal en el repo"
            elif ! cmp -s "$tmp/zip/$f" "$repo/$f"; then
              local pista=""
              if grep -q $'\r' "$repo/$f"; then pista=" (el fichero del repo contiene CR/CRLF)"; fi
              err "[c] $f difiere entre el zip y el repo$pista"
            fi
          done < <(comm -12 "$tmp/lista_zip.txt" "$tmp/lista_repo.txt")
        fi
      fi
    fi
  fi
  if [ "$errores" -eq "$antes" ]; then ok "[c] el zip es idéntico byte a byte a FACTORIADIGITAL/*.conf (${#confs[@]} ficheros)"; fi

  # ---------- (d) id:NNNNNNN únicos y bien formados ----------
  inicio
  : > "$tmp/ids.txt"; : > "$tmp/ids_ok.txt"; : > "$tmp/sinid.txt"
  for c in "${confs[@]}"; do
    # Una "línea lógica" une las que acaban en \ (como hace Apache); se ignoran los comentarios
    # (y la línea siguiente a un comentario que acaba en \, que Apache también trata como comentario).
    # Se lee id:NNN, id:'NNN' e id:"NNN" como acción (no dentro de otra palabra).
    awk -v F="$(basename "$c")" '
      function procesa(txt, n,   linea, tok, ids, bajo, hay_chain) {
        ids = 0
        linea = txt
        while (match(linea, /(^|[^A-Za-z0-9_])id:[\047"]?[^,"\047 \t\\]*/)) {
          tok = substr(linea, RSTART, RLENGTH)
          sub(/^[^i]*id:/, "", tok)
          sub(/^[\047"]/, "", tok)
          print "I\t" F "\t" n "\t" tok
          ids++
          linea = substr(linea, RSTART + RLENGTH)
        }
        bajo = tolower(txt)
        if (bajo ~ /^[ \t]*sec(rule|action)[ \t]/) {
          hay_chain = (bajo ~ /(^|[^a-z0-9_])chain([^a-z0-9_]|$)/)
          if (hijo) { hijo = hay_chain }
          else { if (ids == 0) print "A\t" F "\t" n "\t"; hijo = hay_chain }
        }
      }
      { sub(/\r$/, "") }
      cont_coment { cont_coment = ($0 ~ /\\$/); next }
      !en_logica {
        if ($0 ~ /^[ \t]*#/) { cont_coment = ($0 ~ /\\$/); next }
        ini = NR; buf = ""
      }
      {
        linea = $0
        if (linea ~ /\\$/) { sub(/\\$/, "", linea); buf = buf linea; en_logica = 1; next }
        buf = buf linea; en_logica = 0
        procesa(buf, ini); buf = ""
      }
      END { if (en_logica) procesa(buf, ini) }
    ' "$c" >> "$tmp/ids.txt"
  done
  local fichero linea tok
  while IFS=$'\t' read -r tipo fichero linea tok; do
    if [ "$tipo" = A ]; then
      aviso "[d] $fichero:$linea: SecRule/SecAction sin id: (solo las encadenadas tras 'chain' pueden ir sin id)"
    elif ! [[ "$tok" =~ ^[0-9]+$ ]]; then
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

  # ---------- Aviso: el zip cambió pero distribution no subió respecto a origin/main ----------
  # Solo si ya existe la referencia origin/main en el .git (sin fetch ni red).
  if [ -e "$repo/.git" ] && [ -n "$md5_zip" ] && [ -n "$dist_ref" ] && command -v git >/dev/null 2>&1 \
     && git -C "$repo" rev-parse -q --verify refs/remotes/origin/main >/dev/null 2>&1; then
    local md5_main="" dist_main="" n_main n_act
    if git -C "$repo" show origin/main:FACTORIADIGITAL.zip > "$tmp/main.zip" 2>/dev/null && [ -s "$tmp/main.zip" ]; then
      md5_main="$(md5sum "$tmp/main.zip" | awk '{print $1}')"
    fi
    dist_main="$(git -C "$repo" show origin/main:meta_FACTORIADIGITAL.yaml 2>/dev/null \
      | grep -m1 -oE '^  distribution:[ ]+FACTORIADIGITAL-[0-9]+' | grep -oE '[0-9]+$' || true)"
    n_act="${dist_ref##*-}"
    if [ -n "$md5_main" ] && [ -n "$dist_main" ] && [[ "$n_act" =~ ^[0-9]+$ ]] \
       && [ "$md5_zip" != "$md5_main" ] && [ "$((10#$n_act))" -le "$((10#$dist_main))" ]; then
      aviso "el zip ha cambiado respecto a origin/main pero distribution no subió (FACTORIADIGITAL-$dist_main en main, FACTORIADIGITAL-$n_act aquí): puede que los cPanel no lo bajen"
    fi
  fi

  echo "FIN: $errores errores"
  [ "$errores" -eq 0 ]
}

main "$@"; exit
