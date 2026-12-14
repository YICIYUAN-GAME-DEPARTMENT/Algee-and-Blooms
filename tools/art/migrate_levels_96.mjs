import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const LEVELS_DIR = path.resolve(__dirname, '../../Scenes/Levels');

for (const file of fs.readdirSync(LEVELS_DIR)) {
  if (!file.endsWith('.tscn')) continue;
  const full = path.join(LEVELS_DIR, file);
  const text = fs.readFileSync(full, 'utf8');
  const lines = text.split(/\r?\n/);
  const out = [];
  let inWorld = false;
  let inEntity = false;
  let entityPosIdx = -1;
  let entityCell = null;

  const flushEntity = () => {
    if (inEntity && entityCell && entityPosIdx >= 0) {
      const nx = entityCell[0] * 96 + 48;
      const ny = entityCell[1] * 96 + 48;
      out[entityPosIdx] = `position = Vector2(${nx}, ${ny})`;
    }
    inEntity = false;
    entityPosIdx = -1;
    entityCell = null;
  };

  for (const line of lines) {
    if (line.startsWith('[')) {
      flushEntity();
      inWorld = /^\[node name="World"/.test(line);
      inEntity = /^\[node name="[^"]+" parent="World\/EntityRoot"/.test(line);
      out.push(line);
      continue;
    }
    if (inWorld && line.trim() === 'scale = Vector2(1.5, 1.5)') {
      continue;
    }
    if (inEntity) {
      if (/^position = Vector2\(/.test(line)) {
        entityPosIdx = out.length;
      }
      const cm = line.match(/^cell = Vector2i\((-?\d+),\s*(-?\d+)\)/);
      if (cm) {
        entityCell = [parseInt(cm[1], 10), parseInt(cm[2], 10)];
      }
    }
    out.push(line);
  }
  flushEntity();

  const nextText = out.join('\n');
  if (nextText !== text) {
    fs.writeFileSync(full, nextText, 'utf8');
    console.log(`Updated: ${file}`);
  }
}
