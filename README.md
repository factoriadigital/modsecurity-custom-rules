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

- (a) el MD5 y el SHA512 de `FACTORIADIGITAL.zip` coinciden con **todas** las entradas de `meta_FACTORIADIGITAL.yaml`;
- (b) todas las entradas tienen el mismo `distribution` (`FACTORIADIGITAL-N`) y la misma `url`, la de `main` de este repo;
- (c) el zip contiene exactamente `FACTORIADIGITAL/*.conf` del repo, fichero a fichero y byte a byte;
- (d) los `id:NNNNNNN` son únicos entre todos los `.conf` y solo llevan dígitos (los huecos en la secuencia solo avisan);
- (e) ningún `.conf` está vacío, todos terminan en salto de línea y ninguno tiene NUL.

A mano (desde una copia con saltos de línea LF; en Windows con `core.autocrlf=true` el zip no coincidirá):

    bash scripts/comprobar-coherencia.sh      # sale con 0 si todo cuadra; una línea ERROR: por fallo
    bash scripts/pruebas/ejecutar.sh          # pruebas del propio comprobador (necesita python3)

Lo corre `.github/workflows/comprobar.yml` en cada PR hacia `main` y en cada push a `main`.
No comprueba la sintaxis de ModSecurity ni el efecto de ninguna regla.
