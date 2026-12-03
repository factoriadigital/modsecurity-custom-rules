# Nomenclatura de reglas

## Generar nueva versión

https://www.factoriadigital.com/soporte/en/admin/selfservice/internal/1/interna/article/generar-nueva-version-del-proveedor-factoriadigital-de-modsecurity

## IMPORTANTE: activar los configs nuevos tras publicar

Si la versión nueva añade un archivo `.conf` que un servidor no tenía, el auto-update
del vendor lo instala **inactivo** (`active: 0`) y no bloquea nada hasta activarlo:

    whmapi1 modsec_make_config_active config=modsec_vendor_configs/FACTORIADIGITAL/<archivo>.conf

Tras cada publicación con archivo nuevo, barrer TODA la flota con `scripts/sweep_vendor.sh`
(idempotente; activa lo que falte y reinicia graceful solo si cambió algo).

## IMPORTANTE

Mantener siempre un ID único y secuencial

## Genéricas

Códigos 120xxxx

## Prestashop

Códigos 121xxxx

## WordPress/WooCommerce

Códigos 122xxxx

## Magento

Códigos 123xxxx

## Moodle

Códigos 124xxxx

## Proveedores

Códigos genéricos que nos proporcionarán los propios proveedores de I360, etc. No será necesario modificarlos.

## Comprobación antes de publicar

`scripts/comprobar-coherencia.sh` falla si lo que van a bajar los cPanel no cuadra. Comprueba:

- (a) el MD5 y el SHA512 de `FACTORIADIGITAL.zip` coinciden con **todas** las entradas de `meta_FACTORIADIGITAL.yaml`. El yaml se valida línea a línea contra una lista cerrada de formas válidas (`---`, vacía, comentario, versión sin comillas ni nada detrás, `MD5`/`SHA512`/`distribution`/`url` con dos espacios de sangría, `attributes:` y sus campos): cualquier otra forma (clave entre comillas, comentario tras la versión, estilo en línea, alias, tabulador) o una clave repetida dentro de una versión es un error, nunca se salta;
- (b) todas las entradas tienen el mismo `distribution` (`FACTORIADIGITAL-N`) y la misma `url`, la de `main` de este repo;
- (c) el zip contiene exactamente `FACTORIADIGITAL/*.conf` del repo, fichero a fichero y byte a byte; solo ficheros normales y carpetas (un enlace simbólico u otro tipo, en el zip o en el repo, es un error), y en el repo modo git `100644`. Una entrada repetida es error; una carpeta de más en el zip, aviso;
- (d) los `id:NNNNNNN` (también `id:'N'` e `id:"N"`) son únicos entre todos los `.conf` y solo llevan dígitos; se unen las líneas que acaban en `\` y se ignoran los comentarios. Los huecos en la secuencia y las `SecRule`/`SecAction` sin `id:` (salvo las encadenadas tras `chain`) solo avisan;
- (e) ningún `.conf` está vacío y ninguno tiene NUL (que falte el salto de línea final solo avisa).

Además avisa (sin fallar) si el zip cambió y `distribution` no subió respecto a `origin/main`, pero solo cuando esa referencia ya existe en el clon: el script no hace `fetch` ni usa red (con el `checkout` por defecto de la CI no existe, así que allí no se avisa).

A mano (desde una copia con saltos de línea LF; en Windows con `core.autocrlf=true` el zip no coincidirá):

    bash scripts/comprobar-coherencia.sh      # sale con 0 si todo cuadra; una línea ERROR: por fallo
    bash scripts/pruebas/ejecutar.sh          # pruebas del propio comprobador (necesita python3)

Lo corre `.github/workflows/comprobar.yml` en cada PR hacia `main` y en cada push a `main`. En un PR se ejecuta el script **de `main`** sobre el árbol del PR (segundo `checkout` de `main` en `.main/`), para que un PR no pueda dar verde a su propio check cambiando el script; si `main` aún no tiene el script (el primer PR), se usa el del PR. Las pruebas del comprobador (`scripts/pruebas/ejecutar.sh`) corren siempre con las del propio árbol.

**Límite conocido:** un PR puede cambiar el workflow (por ejemplo desactivar el job con `if: false`, que GitHub cuenta como superado si el check es obligatorio) y la propia CI no lo detecta: un PR que toque `.github/` o `scripts/` sigue necesitando revisión humana.

No comprueba la sintaxis de ModSecurity ni el efecto de ninguna regla.
