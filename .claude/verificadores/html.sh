#!/usr/bin/env bash
# Verificador del agente html: comprueba proyectos/<proyecto>/index.html contra el contrato.
#   .claude/verificadores/html.sh <carpeta del proyecto>
set -uo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/comun.sh" "$@"

HTML="$PROYECTO/index.html"
[ -s "$HTML" ] || { fallo "No existe index.html o está vacío."; terminar; }
T="$(en_una_linea "$HTML" | sin_comentarios '<!--' '-->')"
busca() { printf '%s' "$T" | grep -qiE "$1"; }
cuenta() { printf '%s' "$T" | grep -oiE "$1" | wc -l; }

# Estructura básica
busca '^[[:space:]]*<!doctype html>' || fallo 'Debe empezar por <!doctype html>.'
idioma="$(valor respuestas/html.idioma/valor)"
busca "<html[^>]*lang=\"$idioma\"" || fallo "La etiqueta <html> debe llevar lang=\"$idioma\" (contrato: html.idioma)."
busca '<meta[^>]*charset="?utf-8' || fallo 'Falta <meta charset="utf-8">.'
busca '<meta[^>]*name="viewport"' || fallo 'Falta <meta name="viewport" …>.'
busca '<title>[^<]+</title>' || fallo 'Falta un <title> con texto.'
busca '<link[^>]*href="styles\.css"' || fallo 'Falta <link rel="stylesheet" href="styles.css">.'
for etiqueta in html head body main; do
  [ "$(cuenta "<$etiqueta[ >]")" -eq "$(cuenta "</$etiqueta>")" ] || fallo "<$etiqueta> no está bien abierta y cerrada."
done
[ "$(cuenta '<main[ >]')" -eq 1 ] || fallo 'Debe haber exactamente un <main>.'

# Separación de responsabilidades
busca '<[a-z][^>]*[[:space:]]style=' && fallo 'Hay atributos style="…": los estilos son cosa del agente css.'
busca '<style' && fallo 'Hay etiquetas <style>: los estilos son cosa del agente css.'
busca '<script' && fallo 'Hay <script>: el agente html no escribe JavaScript.'
busca '<img' && fallo 'Hay <img>, pero el proyecto no tiene archivos de imagen.'

# Secciones del contrato: una <section id="…"> por cada una, en orden, y ninguna más
esperadas="$(valores respuestas/html.secciones/valor)"
encontradas="$(printf '%s' "$T" | grep -oiE '<section[^>]*>' | sed -n 's/.*id="\([^"]*\)".*/\1/p')"
[ "$(cuenta '<section[ >]')" -eq "$(printf '%s' "$T" | grep -oiE '<section[^>]*id="[^"]*"' | wc -l)" ] \
  || fallo 'Usa <section id="…"> solo para las secciones del contrato; hay <section> sin id. Para los subapartados usa <div> o <article>.'
[ "$(cuenta '<section[ >]')" -eq "$(cuenta '</section>')" ] || fallo '<section> no está bien abierta y cerrada.'
while read -r s; do
  [ -n "$s" ] || continue
  printf '%s\n' "$encontradas" | grep -qx "$s" || fallo "Falta la sección <section id=\"$s\"> (contrato: html.secciones)."
done <<< "$esperadas"
while read -r s; do
  [ -n "$s" ] || continue
  printf '%s\n' "$esperadas" | grep -qx "$s" || fallo "Sobra la sección id=\"$s\": no está en el contrato."
done <<< "$encontradas"
if [ "$(printf '%s\n' "$encontradas" | grep -xF -f <(printf '%s\n' "$esperadas"))" != "$esperadas" ]; then
  fallo "Las secciones deben ir en el orden del contrato: $(printf '%s ' $esperadas)."
fi

# Textos
marcas="$(printf '%s' "$T" | grep -oE '\[[A-ZÁÉÍÓÚÑ0-9 ]{3,}\]' | wc -l)"
case "$(valor respuestas/html.textos/valor)" in
  ejemplo) [ "$marcas" -eq 0 ] || fallo 'html.textos es "ejemplo": no puede haber marcas como [NOMBRE].' ;;
  huecos)  [ "$marcas" -gt 0 ] || fallo 'html.textos es "huecos": faltan marcas como [NOMBRE DEL LOCAL].' ;;
esac

terminar
