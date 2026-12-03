#!/bin/bash
# Pruebas de scripts/comprobar-coherencia.sh: un caso bueno y casos rotos por cada comprobación (a-e).
# Trabajan siempre con copias temporales sintéticas (nunca con el repo real) y sin red.
# Necesita python3 solo para construir los zip de prueba (no hay `zip` en todas partes).
# Última línea: "RESULTADO: todo OK" o "RESULTADO: FALLO".

main() {
  export LC_ALL=C
  local aqui script
  aqui="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
  script="$aqui/../comprobar-coherencia.sh"

  local PY=""
  if python3 -c 'import zipfile' >/dev/null 2>&1; then PY=python3
  elif python -c 'import zipfile' >/dev/null 2>&1; then PY=python
  else echo "ERROR: hace falta python3 para construir los zip de prueba"; echo "RESULTADO: FALLO"; return 1; fi

  local base
  base="$(mktemp -d)" || { echo "RESULTADO: FALLO"; return 1; }
  trap 'rm -rf "$base"' EXIT

  local fallos=0 total=0 salida codigo

  # Construye zip y yaml coherentes a partir de DIR/FACTORIADIGITAL/*.conf.
  # Variables opcionales: EXTRA_ZIP=nombre añade un fichero que no está en el repo;
  # SYMLINK=nombre.conf deja esa entrada como enlace simbólico (contenido = ruta del .conf del repo);
  # EXTRA_DIR=1 añade una carpeta de más; DUP=nombre.conf añade esa entrada dos veces.
  construir() {
    local d="$1"
    "$PY" -I - "$d" "${EXTRA_ZIP:-}" "${SYMLINK:-}" "${EXTRA_DIR:-}" "${DUP:-}" 2>/dev/null <<'PYEOF'
import os, sys, zipfile
d, extra, symlink, extra_dir, dup = sys.argv[1:6]
carpeta = os.path.join(d, "FACTORIADIGITAL")
fecha = (2026, 12, 2, 6, 58, 0)
with zipfile.ZipFile(os.path.join(d, "FACTORIADIGITAL.zip"), "w", zipfile.ZIP_DEFLATED) as z:
    zi = zipfile.ZipInfo("FACTORIADIGITAL/", fecha)
    zi.external_attr = (0o40755 << 16) | 0x10
    z.writestr(zi, b"")
    if extra_dir:
        zi = zipfile.ZipInfo("FACTORIADIGITAL/sub/", fecha)
        zi.external_attr = (0o40755 << 16) | 0x10
        z.writestr(zi, b"")
    for n in sorted(os.listdir(carpeta)):
        if n.endswith(".conf"):
            zi = zipfile.ZipInfo("FACTORIADIGITAL/" + n, fecha)
            zi.create_system = 3
            zi.compress_type = zipfile.ZIP_DEFLATED
            ruta = os.path.join(carpeta, n)
            if n == symlink:
                zi.external_attr = 0o120777 << 16
                z.writestr(zi, os.path.abspath(ruta).encode())
                continue
            zi.external_attr = 0o100644 << 16
            with open(ruta, "rb") as f:
                datos = f.read()
            z.writestr(zi, datos)
            if n == dup:
                zj = zipfile.ZipInfo("FACTORIADIGITAL/" + n, fecha)
                zj.create_system = 3
                zj.external_attr = 0o100644 << 16
                z.writestr(zj, datos)
    if extra:
        zi = zipfile.ZipInfo("FACTORIADIGITAL/" + extra, fecha)
        zi.create_system = 3
        zi.external_attr = 0o100644 << 16
        z.writestr(zi, b"SecAction \"id:9999999,phase:1,pass\"\n")
PYEOF
    escribir_yaml "$d" "$(md5sum "$d/FACTORIADIGITAL.zip" | awk '{print $1}')"       "$(sha512sum "$d/FACTORIADIGITAL.zip" | awk '{print $1}')"
  }

  escribir_yaml() {
    local d="$1" md5="$2" sha="$3" v
    {
      echo "---"
      for v in 2.9.7 2.9.8 2.9.9; do
        echo "$v:"
        echo "  MD5: $md5"
        echo "  SHA512: $sha"
        echo "  distribution: FACTORIADIGITAL-${DIST:-18}"
        echo "  url: https://raw.githubusercontent.com/factoriadigital/modsecurity-custom-rules/refs/heads/main/FACTORIADIGITAL.zip"
      done
      echo "attributes:"
      echo "  name: 'FactoriaDigital WAF Rules'"
    } > "$d/meta_FACTORIADIGITAL.yaml"
  }

  # Repo de prueba bueno en el directorio DIR.
  nuevo() {
    local d="$base/$1"
    mkdir -p "$d/FACTORIADIGITAL"
    printf '%s\n' '# reglas de prueba' \
      'SecRule REQUEST_URI "@contains /a" "id:1210001,phase:1,deny,status:403,msg:'"'"'a'"'"'"' \
      'SecRule REQUEST_URI "@contains /b" \' \
      '    "id:1210002,phase:1,deny,status:403,msg:'"'"'b'"'"'"' > "$d/FACTORIADIGITAL/000_a.conf"
    printf '%s\n' 'SecAction "id:88345387,phase:1,pass,nolog"' \
      'SecRule ARGS "@rx x" "id:88345388,phase:2,deny,chain"' \
      '  SecRule REQUEST_URI "@rx y" "t:none"' > "$d/FACTORIADIGITAL/121_b.conf"
    construir "$d"
    echo "$d"
  }

  # caso NOMBRE ESPERADO(regex o "ninguno") DIR [prohibido]
  # ESPERADO: patrón que debe aparecer en la salida (ERROR: [x]); con "ninguno" se exige salida 0.
  caso() {
    local nombre="$1" esperado="$2" d="$3" prohibido="${4:-}" ok=1
    total=$((total + 1))
    salida="$(bash "$script" "$d" 2>&1)"; codigo=$?
    if [ "$esperado" = ninguno ]; then
      [ "$codigo" -eq 0 ] || ok=0
      echo "$salida" | grep -q '^FIN: 0 errores$' || ok=0
      [ "$(echo "$salida" | grep -c '^OK:')" -eq 5 ] || ok=0
      echo "$salida" | grep -q '^ERROR:' && ok=0
    else
      [ "$codigo" -ne 0 ] || ok=0
      echo "$salida" | grep -qE "^ERROR: $esperado" || ok=0
      echo "$salida" | grep -qE '^FIN: [1-9][0-9]* errores$' || ok=0
      if [ -n "$prohibido" ] && echo "$salida" | grep -qE "^ERROR: \[[$prohibido]\]"; then ok=0; fi
    fi
    if [ "$ok" -eq 1 ]; then echo "PASA: $nombre"
    else
      fallos=$((fallos + 1)); echo "FALLA: $nombre (código $codigo)"; echo "$salida" | sed 's/^/    | /'
    fi
  }

  # Sobre la última $salida: hay_aviso PATRON NOMBRE / no_hay PATRON NOMBRE
  hay_aviso() {
    total=$((total + 1))
    if echo "$salida" | grep -qE "$1"; then echo "PASA: $2"; else fallos=$((fallos + 1)); echo "FALLA: $2"; echo "$salida" | sed 's/^/    | /'; fi
  }
  no_hay() {
    total=$((total + 1))
    if echo "$salida" | grep -qE "$1"; then fallos=$((fallos + 1)); echo "FALLA: $2"; echo "$salida" | sed 's/^/    | /'; else echo "PASA: $2"; fi
  }

  # Repo git de prueba con origin/main apuntando a la confirmación actual.
  git_main() {
    git -C "$1" init -q 2>/dev/null; git -C "$1" add -A
    git -C "$1" -c user.name=t -c user.email=t@t.t -c commit.gpgsign=false commit -qm base
    git -C "$1" update-ref refs/remotes/origin/main HEAD
  }

  local d

  d="$(nuevo bueno)";                       caso "bueno: todo coherente" ninguno "$d"

  d="$(nuevo hueco)"; printf '%s\n' 'SecAction "id:1210010,phase:1,pass"' >> "$d/FACTORIADIGITAL/000_a.conf"; construir "$d"
  caso "bueno con huecos en ids: solo aviso, no falla" ninguno "$d"
  echo "$salida" | grep -q '^AVISO: \[d\] huecos' && { total=$((total + 1)); echo "PASA: el hueco se avisa"; } || { total=$((total + 1)); fallos=$((fallos + 1)); echo "FALLA: el hueco no se avisó"; }

  # (a)
  d="$(nuevo a1)"; sed -i '0,/MD5: .*/s//MD5: 00000000000000000000000000000000/' "$d/meta_FACTORIADIGITAL.yaml"
  caso "a: MD5 de una entrada del yaml distinto" '\[a\] 2.9.7: MD5' "$d" bcde
  d="$(nuevo a2)"; sed -i '0,/SHA512: .*/s//SHA512: 0000/' "$d/meta_FACTORIADIGITAL.yaml"
  caso "a: SHA512 de una entrada del yaml distinto" '\[a\] 2.9.7: SHA512' "$d" bcde
  d="$(nuevo a3)"; sed -i "/^2.9.9:/,/SHA512/s/MD5: .*/MD5: 11111111111111111111111111111111/" "$d/meta_FACTORIADIGITAL.yaml"
  caso "a: solo la última entrada del yaml tiene otro MD5" '\[a\] 2.9.9: MD5' "$d" bcde
  d="$(nuevo a4)"; sleep 0; "$PY" -I -c 'import sys;open(sys.argv[1],"ab").write(b"x")' "$d/FACTORIADIGITAL.zip" 2>/dev/null
  caso "a: zip modificado sin actualizar el yaml" '\[a\]' "$d"
  d="$(nuevo a5)"; rm "$d/FACTORIADIGITAL.zip"
  caso "a: falta el zip" '\[a\] no existe FACTORIADIGITAL.zip' "$d"
  d="$(nuevo a6)"; rm "$d/meta_FACTORIADIGITAL.yaml"
  caso "a: falta el yaml" '\[a\] no existe meta_FACTORIADIGITAL.yaml' "$d"

  # (b)
  d="$(nuevo b1)"; sed -i '/^2.9.9:/,/distribution/s/FACTORIADIGITAL-18/FACTORIADIGITAL-17/' "$d/meta_FACTORIADIGITAL.yaml"
  caso "b: una entrada con otro distribution" '\[b\] 2.9.9: distribution' "$d" acde
  d="$(nuevo b2)"; sed -i 's|refs/heads/main|refs/heads/dev|' "$d/meta_FACTORIADIGITAL.yaml"
  caso "b: url que no apunta a main" '\[b\] .*no es la esperada' "$d" acde
  d="$(nuevo b3)"; sed -i '0,/url: .*/s||url: https://raw.githubusercontent.com/otro/repo/refs/heads/main/FACTORIADIGITAL.zip|' "$d/meta_FACTORIADIGITAL.yaml"
  caso "b: una entrada con otra url" '\[b\] 2.9.8: url distinta|\[b\] 2.9.7: url' "$d" acde

  # (c)
  d="$(nuevo c1)"; printf '%s\n' 'SecAction "id:1210003,phase:1,pass"' >> "$d/FACTORIADIGITAL/000_a.conf"
  caso "c: un .conf cambiado sin regenerar el zip" '\[c\] FACTORIADIGITAL/000_a.conf difiere' "$d" abde
  d="$(nuevo c2)"; printf '%s\n' 'SecAction "id:1210020,phase:1,pass"' > "$d/FACTORIADIGITAL/122_nuevo.conf"
  caso "c: .conf en el repo que no está en el zip" '\[c\] falta en el zip .*122_nuevo.conf' "$d" abde
  d="$(nuevo c3)"; EXTRA_ZIP=sobra.conf construir "$d"
  caso "c: fichero de más en el zip" '\[c\] el zip tiene un fichero .*sobra.conf' "$d" abde
  d="$(nuevo c4)"; rm "$d/FACTORIADIGITAL/121_b.conf"
  caso "c: .conf del zip que falta en el repo" '\[c\] el zip tiene un fichero .*121_b.conf' "$d" abde

  # (d) (con zip y yaml regenerados para aislar el fallo)
  d="$(nuevo d1)"; printf '%s\n' 'SecAction "id:1210002,phase:1,pass"' >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: id repetido entre ficheros" '\[d\] id:1210002 repetido' "$d" abce
  d="$(nuevo d2)"; printf '%s\n' 'SecAction "id:12x4,phase:1,pass"' >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: id con caracteres que no son dígitos" '\[d\] .*id mal formado' "$d" abce
  d="$(nuevo d3)"; printf '%s\n' 'SecAction "id:,phase:1,pass"' >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: id vacío" '\[d\] .*id mal formado' "$d" abce
  d="$(nuevo d4)"; printf '%s\n' 'SecAction "id:1210001,phase:1,pass"' >> "$d/FACTORIADIGITAL/000_a.conf"; construir "$d"
  caso "d: id repetido dentro del mismo fichero" '\[d\] id:1210001 repetido' "$d" abce

  # (e)
  d="$(nuevo e1)"; : > "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "e: .conf vacío" '\[e\] FACTORIADIGITAL/121_b.conf está vacío' "$d" abc
  d="$(nuevo e2)"; printf '%s' 'SecAction "id:1210009,phase:1,pass"' >> "$d/FACTORIADIGITAL/000_a.conf"; construir "$d"
  total=$((total + 1)); salida="$(bash "$script" "$d" 2>&1)"; codigo=$?
  if [ "$codigo" -eq 0 ] && echo "$salida" | grep -q '^AVISO: \[e\] FACTORIADIGITAL/000_a.conf no termina en salto'; then echo "PASA: e: .conf sin salto de línea final solo avisa"; else fallos=$((fallos + 1)); echo "FALLA: e: .conf sin salto de línea final solo avisa"; fi
  d="$(nuevo e3)"; printf '\000\n' >> "$d/FACTORIADIGITAL/000_a.conf"; construir "$d"
  caso "e: .conf con un NUL" '\[e\] FACTORIADIGITAL/000_a.conf contiene caracteres NUL' "$d" abcd


  # ---- ronda 1 de revisión (Opus): cada hallazgo, un caso que falla sin la corrección ----
  # 1. yaml: ninguna línea se salta sin avisar (se añade una versión detrás de attributes:)
  d="$(nuevo y1)"; printf '%s
' '"2.9.17":' '  MD5: 0' '  SHA512: 0' '  distribution: FACTORIADIGITAL-18' '  url: x' >> "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: clave de versión entre comillas" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo y2)"; printf '%s
' '2.9.17: # nueva' '  MD5: 0' '  SHA512: 0' '  distribution: FACTORIADIGITAL-18' '  url: x' >> "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: comentario detrás de la clave de versión" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo y3)"; printf '%s
' '2.9.17: {MD5: 0, SHA512: 0, distribution: FACTORIADIGITAL-18, url: x}' >> "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: entrada en estilo en línea {...}" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo y4)"; printf '%s
' '2.9.17: *ancla' >> "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: alias *x" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo y5)"; sed -i '0,/^  MD5:/s//	MD5:/' "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: campo sangrado con tabulador" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo y6)"; sed -i '0,/^  SHA512:/s//  "SHA512":/' "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: clave de campo entre comillas" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo y7)"; printf '%s
' 'algo suelto' >> "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: línea desconocida" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo y8)"; printf '%s
' '  - elemento' >> "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: elemento de lista dentro de attributes" '\[a\] yaml línea' "$d" bcde

  # 2. clave repetida dentro de una versión (la primera es correcta: sin la corrección pasaría)
  d="$(nuevo r1)"; sed -i '0,/^  url:/s//  MD5: 11111111111111111111111111111111\n&/' "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: MD5 repetido dentro de una versión" '\[a\] yaml línea .*repetida' "$d" bcde
  # 2b. tabulador dentro de un valor: el lector del cPanel no vería lo mismo
  d="$(nuevo t1)"; sed -i "0,/^  MD5: .*/s//&"$'\t'"x/" "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: tabulador dentro de un valor" '\[a\] yaml línea' "$d" bcde
  d="$(nuevo t2)"; printf '%s\n' 'attributes:' $'  owner: x\ry: 9.9.9:' >> "$d/meta_FACTORIADIGITAL.yaml"
  caso "yaml: CR suelto dentro de una linea de attributes" '\[a\] yaml línea' "$d" bcde

  # 3. enlaces simbólicos y tipos raros
  d="$(nuevo s1)"; SYMLINK=000_a.conf construir "$d"
  caso "zip: .conf que es un enlace simbólico a la ruta del .conf del repo" '\[c\] ' "$d" abde
  if command -v git >/dev/null 2>&1; then
    d="$(nuevo s2)"; git_main "$d"; git -C "$d" update-index --chmod=+x FACTORIADIGITAL/000_a.conf
    caso "repo: .conf con modo git 100755" '\[c\] .*modo git 100755' "$d" abde
  fi
  d="$(nuevo s3)"; EXTRA_DIR=1 construir "$d"
  caso "zip: carpeta de más solo avisa" ninguno "$d"
  hay_aviso '^AVISO: \[c\] el zip tiene una carpeta de más: FACTORIADIGITAL/sub/' "la carpeta de más se avisa"
  d="$(nuevo s4)"; DUP=121_b.conf construir "$d"
  caso "zip: entrada repetida, con mensaje propio" '\[c\] entrada repetida en el zip: FACTORIADIGITAL/121_b.conf' "$d" abde

  # 5. bajos: comillas en el id, líneas continuadas, comentarios
  d="$(nuevo q1)"; printf '%s
' "SecAction \"id:'1210002',phase:1,pass\"" >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: id con comillas simples repetido" '\[d\] id:1210002 repetido' "$d" abce
  d="$(nuevo q2)"; printf '%s
' "SecAction 'id:\"1210030\",phase:1,pass'" "SecAction \"id:'1210031',phase:1,pass\"" >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: id:\"N\" e id:'N' bien formados" ninguno "$d"
  d="$(nuevo q3)"; printf '%s
' 'SecAction "id:12100\' '01,phase:1,pass"' >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: id partido por una línea que acaba en barra (repite 1210001)" '\[d\] id:1210001 repetido' "$d" abce
  d="$(nuevo q4)"; printf '%s
' '# regla desactivada \' 'SecAction "id:1210001,phase:1,pass"' >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: la línea tras un comentario que acaba en barra es comentario" ninguno "$d"
  d="$(nuevo q5)"; printf '%s
' '# SecAction "id:1210001,phase:1,pass"' >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: un id en una línea de comentario no cuenta" ninguno "$d"

  # 6. avisos (no errores)
  d="$(nuevo n1)"; printf '%s
' 'SecAction "phase:1,pass"' >> "$d/FACTORIADIGITAL/121_b.conf"; construir "$d"
  caso "d: regla sin id solo avisa" ninguno "$d"
  hay_aviso '^AVISO: \[d\] 121_b.conf:[0-9]+: SecRule/SecAction sin id' "la regla sin id se avisa"
  d="$(nuevo n2)"
  caso "d: reglas con id, continuadas o encadenadas, no dan aviso de sin id" ninguno "$d"
  no_hay 'sin id' "ningún aviso de sin id en el repo bueno"
  if command -v git >/dev/null 2>&1; then
    d="$(nuevo n3)"; git_main "$d"; printf '%s
' 'SecAction "id:1210003,phase:1,pass"' >> "$d/FACTORIADIGITAL/000_a.conf"; construir "$d"
    caso "zip cambiado sin subir distribution: solo avisa" ninguno "$d"
    hay_aviso '^AVISO: el zip ha cambiado .* distribution no subió' "se avisa que distribution no subió"
    d="$(nuevo n4)"; git_main "$d"; printf '%s
' 'SecAction "id:1210003,phase:1,pass"' >> "$d/FACTORIADIGITAL/000_a.conf"; DIST=19 construir "$d"
    caso "zip cambiado con distribution subido: sin aviso" ninguno "$d"
    no_hay 'distribution no subió' "no hay aviso si distribution subió"
    d="$(nuevo n5)"; git_main "$d"
    caso "zip igual que origin/main: sin aviso" ninguno "$d"
    no_hay 'distribution no subió' "no hay aviso si el zip no cambió"
  fi


  # ---------- generar-version.sh ----------
  # Pruebas sobre copias temporales: nunca se toca el repo real. Necesita `zip` (la CI lo instala).
  local gen="$aqui/../generar-version.sh" gcod gsal
  gv() { gsal="$(bash "$gen" "$@" 2>&1)"; gcod=$?; }
  gv_ok() {  # gv_ok NOMBRE CONDICION(0/1)
    total=$((total + 1))
    if [ "$2" -eq 1 ]; then echo "PASA: $1"; else fallos=$((fallos + 1)); echo "FALLA: $1 (código $gcod)"; echo "$gsal" | sed 's/^/    | /'; fi
  }
  if ! command -v zip >/dev/null 2>&1; then
    total=$((total + 1)); fallos=$((fallos + 1)); echo "FALLA: generar-version: falta el comando zip (instalarlo para probar)"
  else
    local h1 h2 h3 h4 dd
    d="$(nuevo g1)"; printf '%s\n' 'SecAction "id:1210003,phase:1,pass"' >> "$d/FACTORIADIGITAL/000_a.conf"
    h1="$(md5sum "$d/FACTORIADIGITAL.zip" "$d/meta_FACTORIADIGITAL.yaml" | awk '{print $1}')"
    gv --version 19 "$d"
    gv_ok "generar: sin --aplicar sale 0 y dice simulación" "$([ "$gcod" -eq 0 ] && echo "$gsal" | grep -q '^FIN: simulación' && echo 1 || echo 0)"
    gv_ok "generar: la simulación enseña 18 -> 19" "$(echo "$gsal" | grep -q 'FACTORIADIGITAL-18 -> FACTORIADIGITAL-19' && echo 1 || echo 0)"
    h2="$(md5sum "$d/FACTORIADIGITAL.zip" "$d/meta_FACTORIADIGITAL.yaml" | awk '{print $1}')"
    gv_ok "generar: la simulación no escribe nada en el repo" "$([ "$h1" = "$h2" ] && echo 1 || echo 0)"
    gv_ok "generar: antes de aplicar, el zip viejo ya no cuadra con el .conf cambiado" "$(bash "$script" "$d" >/dev/null 2>&1 && echo 0 || echo 1)"

    dd="$base/g1b"; cp -r "$d" "$dd"
    gv --version 19 --aplicar "$d"
    gv_ok "generar: --aplicar sale 0" "$([ "$gcod" -eq 0 ] && echo "$gsal" | grep -q '^FIN: aplicado FACTORIADIGITAL-19' && echo 1 || echo 0)"
    salida="$(bash "$script" "$d" 2>&1)"; codigo=$?
    gv_ok "generar: tras aplicar, comprobar-coherencia da 0 errores" "$([ "$codigo" -eq 0 ] && echo "$salida" | grep -q '^FIN: 0 errores$' && echo 1 || echo 0)"
    gv_ok "generar: las 3 entradas del yaml pasan a FACTORIADIGITAL-19" "$([ "$(grep -c '^  distribution: FACTORIADIGITAL-19$' "$d/meta_FACTORIADIGITAL.yaml")" -eq 3 ] && [ "$(grep -c 'FACTORIADIGITAL-18' "$d/meta_FACTORIADIGITAL.yaml")" -eq 0 ] && echo 1 || echo 0)"
    gv_ok "generar: la url y attributes quedan intactos" "$([ "$(grep -c '^  url: https://raw.githubusercontent.com/factoriadigital/modsecurity-custom-rules/refs/heads/main/FACTORIADIGITAL.zip$' "$d/meta_FACTORIADIGITAL.yaml")" -eq 3 ] && grep -q "^  name: 'FactoriaDigital WAF Rules'$" "$d/meta_FACTORIADIGITAL.yaml" && echo 1 || echo 0)"
    gv_ok "generar: el zip nuevo lleva el .conf nuevo" "$(unzip -p "$d/FACTORIADIGITAL.zip" FACTORIADIGITAL/000_a.conf | grep -q 'id:1210003' && echo 1 || echo 0)"
    gv_ok "generar: sin fichero temporal sobrante en el repo" "$([ -z "$(find "$d" -maxdepth 1 \( -name '.FACTORIADIGITAL*' -o -name '.meta*' \))" ] && echo 1 || echo 0)"
    # Reproducible: mismo contenido, mismo zip (en otra carpeta y otra ejecución).
    gv --version 19 --aplicar "$dd"; h3="$(md5sum < "$d/FACTORIADIGITAL.zip")"; h4="$(md5sum < "$dd/FACTORIADIGITAL.zip")"
    gv_ok "generar: el zip es reproducible (dos copias iguales dan el mismo zip)" "$([ "$h3" = "$h4" ] && echo 1 || echo 0)"
    gv --version 19 "$d"
    gv_ok "generar: repetir la misma versión falla (no retrocede ni repite)" "$([ "$gcod" -ne 0 ] && echo "$gsal" | grep -q '^ERROR: la versión 19 no es mayor' && echo 1 || echo 0)"
    gv --version 20 "$d"
    gv_ok "generar: la versión siguiente sí vale" "$([ "$gcod" -eq 0 ] && echo 1 || echo 0)"

    d="$(nuevo g2)"; gv --version 17 "$d"
    gv_ok "generar: versión menor que la publicada (17 < 18) falla" "$([ "$gcod" -ne 0 ] && echo "$gsal" | grep -q '^ERROR: la versión 17 no es mayor' && echo 1 || echo 0)"
    gv "$d"
    gv_ok "generar: sin --version sale distinto de 0" "$([ "$gcod" -ne 0 ] && echo "$gsal" | grep -q '^ERROR: --version' && echo 1 || echo 0)"
    gv --version abc "$d"
    gv_ok "generar: --version no numérica falla" "$([ "$gcod" -ne 0 ] && echo 1 || echo 0)"
    d="$(nuevo g3)"; sed -i '0,/^  SHA512:.*/{//d}' "$d/meta_FACTORIADIGITAL.yaml"
    h1="$(md5sum < "$d/meta_FACTORIADIGITAL.yaml")"; gv --version 19 --aplicar "$d"
    gv_ok "generar: yaml con una entrada sin SHA512 falla y no escribe" "$([ "$gcod" -ne 0 ] && echo "$gsal" | grep -q '^ERROR: el yaml no cuadra' && [ "$h1" = "$(md5sum < "$d/meta_FACTORIADIGITAL.yaml")" ] && echo 1 || echo 0)"
    d="$(nuevo g4)"; : > "$d/FACTORIADIGITAL/121_b.conf"; gv --version 19 "$d"
    gv_ok "generar: un .conf vacío falla" "$([ "$gcod" -ne 0 ] && echo "$gsal" | grep -q '^ERROR: 121_b.conf está vacío' && echo 1 || echo 0)"
    d="$(nuevo g5)"; printf 'SecAction "id:1210001,phase:1,pass"\n' >> "$d/FACTORIADIGITAL/121_b.conf"
    h1="$(md5sum < "$d/FACTORIADIGITAL.zip")"; gv --version 19 --aplicar "$d"
    gv_ok "generar: id duplicado entre .conf no se publica (coherencia falla, no escribe)" "$([ "$gcod" -ne 0 ] && echo "$gsal" | grep -q 'no pasa comprobar-coherencia' && [ "$h1" = "$(md5sum < "$d/FACTORIADIGITAL.zip")" ] && echo 1 || echo 0)"
    d="$(nuevo g6)"; printf 'SecAction "id:1210040,phase:1,pass"\r\n' >> "$d/FACTORIADIGITAL/121_b.conf"; gv --version 19 "$d"
    gv_ok "generar: un .conf con CR (checkout de Windows) falla" "$([ "$gcod" -ne 0 ] && echo "$gsal" | grep -q 'retornos de carro' && echo 1 || echo 0)"
  fi

  echo "---"
  echo "casos: $total, fallos: $fallos"
  if [ "$fallos" -eq 0 ]; then echo "RESULTADO: todo OK"; return 0; fi
  echo "RESULTADO: FALLO"; return 1
}

main "$@"; exit
