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
  # Variable EXTRA_ZIP=nombre añade al zip un fichero que no está en el repo.
  construir() {
    local d="$1"
    "$PY" -I - "$d" "${EXTRA_ZIP:-}" <<'PYEOF'
import os, sys, zipfile
d, extra = sys.argv[1], sys.argv[2]
carpeta = os.path.join(d, "FACTORIADIGITAL")
fecha = (2026, 12, 2, 6, 58, 0)
with zipfile.ZipFile(os.path.join(d, "FACTORIADIGITAL.zip"), "w", zipfile.ZIP_DEFLATED) as z:
    zi = zipfile.ZipInfo("FACTORIADIGITAL/", fecha)
    zi.external_attr = (0o40755 << 16) | 0x10
    z.writestr(zi, b"")
    for n in sorted(os.listdir(carpeta)):
        if n.endswith(".conf"):
            zi = zipfile.ZipInfo("FACTORIADIGITAL/" + n, fecha)
            zi.compress_type = zipfile.ZIP_DEFLATED
            with open(os.path.join(carpeta, n), "rb") as f:
                z.writestr(zi, f.read())
    if extra:
        zi = zipfile.ZipInfo("FACTORIADIGITAL/" + extra, fecha)
        z.writestr(zi, b"SecAction \"id:9999999,phase:1,pass\"\n")
PYEOF
    escribir_yaml "$d" "$(md5sum "$d/FACTORIADIGITAL.zip" | awk '{print $1}')" \
      "$(sha512sum "$d/FACTORIADIGITAL.zip" | awk '{print $1}')"
  }

  escribir_yaml() {
    local d="$1" md5="$2" sha="$3" v
    {
      echo "---"
      for v in 2.9.7 2.9.8 2.9.9; do
        echo "$v:"
        echo "  MD5: $md5"
        echo "  SHA512: $sha"
        echo "  distribution: FACTORIADIGITAL-18"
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

  echo "---"
  echo "casos: $total, fallos: $fallos"
  if [ "$fallos" -eq 0 ]; then echo "RESULTADO: todo OK"; return 0; fi
  echo "RESULTADO: FALLO"; return 1
}

main "$@"; exit
