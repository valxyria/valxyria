// Recibe un JSON por POST en /guardar?nombre=<nombre> y lo guarda en
// tools/nginx/estado/recibido/<nombre>.json. Es lo único que puede escribir
// una web, y siempre dentro de la jaula.
import fs from 'fs';

const MAX = 1024 * 1024;

function responder(r, codigo, texto) {
  r.headersOut['Content-Type'] = 'text/plain; charset=utf-8';
  r.return(codigo, texto + '\n');
}

function guardar(r) {
  if (r.method !== 'POST') {
    return responder(r, 405, 'Solo POST');
  }
  const nombre = r.args.nombre || '';
  if (!/^[a-z0-9-]{1,40}$/.test(nombre)) {
    return responder(r, 400, 'Nombre no válido');
  }
  const cuerpo = r.requestText;
  if (!cuerpo || cuerpo.length > MAX) {
    return responder(r, 400, 'Cuerpo vacío o demasiado grande');
  }
  try {
    JSON.parse(cuerpo);
  } catch (e) {
    return responder(r, 400, 'JSON no válido');
  }
  const destino = r.variables.dir_recibido + '/' + nombre + '.json';
  try {
    fs.writeFileSync(destino + '.tmp', cuerpo);
    fs.renameSync(destino + '.tmp', destino);
  } catch (e) {
    return responder(r, 500, 'No se pudo guardar');
  }
  return responder(r, 200, 'Guardado');
}

export default { guardar };
