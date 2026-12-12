'use strict';
// A replay manifest is one SQF array written by the exporter, and the runtime
// revision is its last element. Both the exporter and the mission packer read
// that element, so the split lives here once.

// Split at top-level commas only, so a warning string that holds a comma or a
// bracket stays one field. Each field keeps its source text.
function fields(text) {
  const body = String(text).trim();
  if (body[0] !== '[' || body[body.length-1] !== ']') return [];
  const found = [];
  let depth = 0, start = 1;
  for (let i=1; i<body.length-1; i++) {
    const c = body[i];
    if (c === '"') {
      i++;
      while (i < body.length-1) {
        if (body[i] === '"') {
          if (body[i+1] === '"') { i += 2; continue; }
          break;
        }
        i++;
      }
    } else if (c === '[') depth++;
    else if (c === ']') depth--;
    else if (c === ',' && depth === 0) { found.push(body.slice(start, i)); start = i+1; }
  }
  found.push(body.slice(start, body.length-1));
  return found.map(field => field.trim());
}

// The runtime revision the exporter appended as element 11, or empty for a
// manifest that carries none. The value must be a quoted string.
function revision(text) {
  const list = fields(text);
  if (list.length < 12) return '';
  const field = list[11];
  if (field.length < 2 || field[0] !== '"' || field[field.length-1] !== '"') return '';
  return field.slice(1, -1).replace(/""/g, '"');
}

module.exports = { fields, revision };
