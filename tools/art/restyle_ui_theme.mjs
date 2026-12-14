import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const __dirname = path.dirname(fileURLToPath(import.meta.url));
const ROOT = path.resolve(__dirname, '../..');

function updateTheme() {
  const themePath = path.join(ROOT, 'UI/Theme/GardenTheme.tres');
  let text = fs.readFileSync(themePath, 'utf8');

  const styleReplacements = [
    // Charcoal Ink focus & shadows & borders
    ['border_color = Color(1, 0.91, 0.58, 0.95)', 'border_color = Color(0.271, 0.847, 0.91, 0.95)'],
    // ButtonHover
    ['bg_color = Color(0.79, 0.933, 0.82, 1)', 'bg_color = Color(0.898, 0.914, 0.847, 1)'],
    ['border_color = Color(0.278, 0.557, 0.365, 1)', 'border_color = Color(0.157, 0.188, 0.18, 0.95)'],
    ['shadow_color = Color(0.18, 0.31, 0.22, 0.22)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.2)'],
    // ButtonNormal / IconNormal / TitlePill / SoftPanel / LineEdit / Card
    ['bg_color = Color(1, 0.976, 0.886, 0.96)', 'bg_color = Color(0.961, 0.902, 0.816, 0.97)'],
    ['border_color = Color(0.314, 0.514, 0.365, 0.7)', 'border_color = Color(0.157, 0.188, 0.18, 0.88)'],
    ['shadow_color = Color(0.18, 0.31, 0.22, 0.16)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.16)'],
    // ButtonPressed
    ['bg_color = Color(0.49, 0.729, 0.541, 1)', 'bg_color = Color(0.29, 0.42, 0.329, 1)'],
    ['border_color = Color(0.208, 0.408, 0.282, 1)', 'border_color = Color(0.157, 0.188, 0.18, 1)'],
    // ButtonDisabled
    ['bg_color = Color(0.945, 0.937, 0.871, 0.72)', 'bg_color = Color(0.89, 0.85, 0.79, 0.72)'],
    ['border_color = Color(0.45, 0.56, 0.48, 0.3)', 'border_color = Color(0.157, 0.188, 0.18, 0.32)'],
    // IconNormal/Disabled/Card
    ['border_color = Color(0.314, 0.514, 0.365, 0.72)', 'border_color = Color(0.157, 0.188, 0.18, 0.88)'],
    ['shadow_color = Color(0.08, 0.16, 0.1, 0.28)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.24)'],
    ['shadow_color = Color(0.08, 0.16, 0.1, 0.32)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.28)'],
    ['bg_color = Color(0.93, 0.925, 0.86, 0.72)', 'bg_color = Color(0.88, 0.84, 0.78, 0.72)'],
    ['border_color = Color(0.45, 0.56, 0.48, 0.28)', 'border_color = Color(0.157, 0.188, 0.18, 0.3)'],
    // Active / Apricot buttons & badges
    ['border_color = Color(0.718, 0.329, 0.212, 0.9)', 'border_color = Color(0.157, 0.188, 0.18, 0.92)'],
    ['border_color = Color(0.718, 0.329, 0.212, 1)', 'border_color = Color(0.157, 0.188, 0.18, 1)'],
    ['border_color = Color(0.718, 0.329, 0.212, 0.85)', 'border_color = Color(0.157, 0.188, 0.18, 0.9)'],
    ['border_color = Color(0.718, 0.329, 0.212, 0.8)', 'border_color = Color(0.157, 0.188, 0.18, 0.92)'],
    ['border_color = Color(0.557, 0.251, 0.173, 1)', 'border_color = Color(0.157, 0.188, 0.18, 1)'],
    // LevelCard
    ['bg_color = Color(1, 0.988, 0.933, 1)', 'bg_color = Color(0.961, 0.902, 0.816, 1)'],
    ['border_color = Color(0.314, 0.514, 0.365, 0.65)', 'border_color = Color(0.157, 0.188, 0.18, 0.88)'],
    ['shadow_color = Color(0.14, 0.26, 0.18, 0.16)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.18)'],
    ['bg_color = Color(0.87, 0.96, 0.885, 1)', 'bg_color = Color(0.905, 0.918, 0.855, 1)'],
    ['border_color = Color(0.24, 0.53, 0.34, 1)', 'border_color = Color(0.157, 0.188, 0.18, 0.96)'],
    ['shadow_color = Color(0.14, 0.26, 0.18, 0.22)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.24)'],
    ['bg_color = Color(0.75, 0.9, 0.78, 1)', 'bg_color = Color(0.82, 0.84, 0.76, 1)'],
    // FailBanner
    ['bg_color = Color(0.26, 0.08, 0.1, 0.88)', 'bg_color = Color(0.19, 0.12, 0.13, 0.93)'],
    ['border_color = Color(0.95, 0.48, 0.46, 0.9)', 'border_color = Color(0.941, 0.573, 0.557, 0.95)'],
    // TitlePill / SoftPanel
    ['bg_color = Color(1, 0.984, 0.914, 0.92)', 'bg_color = Color(0.961, 0.902, 0.816, 0.95)'],
    ['border_color = Color(0.345, 0.58, 0.408, 0.62)', 'border_color = Color(0.157, 0.188, 0.18, 0.88)'],
    ['shadow_color = Color(0.08, 0.16, 0.1, 0.24)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.22)'],
    // LengthBar -> Charlie Terminal Cyan gauge
    ['bg_color = Color(0.84, 0.9, 0.81, 1)', 'bg_color = Color(0.22, 0.26, 0.25, 1)'],
    ['bg_color = Color(0.36, 0.69, 0.45, 1)', 'bg_color = Color(0.271, 0.847, 0.91, 1)'],
    // KeyHint & KeyCap
    ['bg_color = Color(0.22, 0.42, 0.3, 0.92)', 'bg_color = Color(0.157, 0.188, 0.18, 0.94)'],
    ['bg_color = Color(1, 0.992, 0.945, 1)', 'bg_color = Color(0.961, 0.902, 0.816, 1)'],
    ['border_color = Color(0.314, 0.514, 0.365, 0.75)', 'border_color = Color(0.157, 0.188, 0.18, 0.9)'],
    // BadgeMuted
    ['bg_color = Color(0.73, 0.85, 0.75, 1)', 'bg_color = Color(0.62, 0.64, 0.61, 1)'],
    ['border_color = Color(0.45, 0.64, 0.5, 0.85)', 'border_color = Color(0.157, 0.188, 0.18, 0.85)'],
    // GardenPanel
    ['bg_color = Color(1, 0.965, 0.847, 0.97)', 'bg_color = Color(0.961, 0.902, 0.816, 0.97)'],
    ['border_color = Color(0.294, 0.514, 0.357, 0.82)', 'border_color = Color(0.157, 0.188, 0.18, 0.9)'],
    ['shadow_color = Color(0.06, 0.12, 0.08, 0.35)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.32)'],
    // Separator
    ['color = Color(0.353, 0.565, 0.4, 0.45)', 'color = Color(0.157, 0.188, 0.18, 0.28)'],
    // ResultPanel
    ['bg_color = Color(1, 0.969, 0.867, 0.99)', 'bg_color = Color(0.961, 0.902, 0.816, 0.99)'],
    ['border_color = Color(0.929, 0.561, 0.345, 0.92)', 'border_color = Color(0.157, 0.188, 0.18, 0.92)'],
    ['shadow_color = Color(0.04, 0.1, 0.06, 0.4)', 'shadow_color = Color(0.157, 0.188, 0.18, 0.36)'],
    // SoftPanel
    ['bg_color = Color(1, 0.984, 0.914, 0.95)', 'bg_color = Color(0.961, 0.902, 0.816, 0.96)'],
    ['border_color = Color(0.345, 0.58, 0.408, 0.65)', 'border_color = Color(0.157, 0.188, 0.18, 0.88)'],
    // StatPill
    ['bg_color = Color(0.86, 0.95, 0.86, 0.96)', 'bg_color = Color(0.91, 0.855, 0.765, 0.98)'],
    ['border_color = Color(0.337, 0.561, 0.396, 0.62)', 'border_color = Color(0.157, 0.188, 0.18, 0.65)'],
    // InsetCard & TabPanel
    ['bg_color = Color(0.957, 0.937, 0.835, 1)', 'bg_color = Color(0.918, 0.855, 0.757, 1)'],
    ['border_color = Color(0.345, 0.58, 0.408, 0.3)', 'border_color = Color(0.157, 0.188, 0.18, 0.35)'],
    // LineEdit
    ['border_color = Color(0.314, 0.514, 0.365, 0.55)', 'border_color = Color(0.157, 0.188, 0.18, 0.7)'],
    ['bg_color = Color(0.945, 0.937, 0.871, 0.8)', 'bg_color = Color(0.88, 0.84, 0.78, 0.8)'],
    // TabHover
    ['bg_color = Color(0.79, 0.933, 0.82, 0.45)', 'bg_color = Color(0.898, 0.914, 0.847, 0.5)'],
    ['border_color = Color(0.278, 0.557, 0.365, 0.35)', 'border_color = Color(0.157, 0.188, 0.18, 0.4)'],
    // SliderTrack & ScrollBar
    ['bg_color = Color(0.851, 0.902, 0.812, 1)', 'bg_color = Color(0.431, 0.463, 0.455, 0.85)'],
    ['bg_color = Color(0.314, 0.514, 0.365, 0.1)', 'bg_color = Color(0.157, 0.188, 0.18, 0.12)'],
    ['bg_color = Color(0.314, 0.514, 0.365, 0.55)', 'bg_color = Color(0.29, 0.42, 0.329, 0.65)'],
    ['bg_color = Color(0.314, 0.514, 0.365, 0.8)', 'bg_color = Color(0.157, 0.188, 0.18, 0.8)'],
    // Popup & Tooltip
    ['bg_color = Color(1, 0.984, 0.914, 1)', 'bg_color = Color(0.961, 0.902, 0.816, 1)'],
    ['border_color = Color(0.314, 0.514, 0.365, 0.8)', 'border_color = Color(0.157, 0.188, 0.18, 0.88)'],
    ['bg_color = Color(1, 0.984, 0.914, 0.98)', 'bg_color = Color(0.961, 0.902, 0.816, 0.98)'],
    ['border_color = Color(0.314, 0.514, 0.365, 0.7)', 'border_color = Color(0.157, 0.188, 0.18, 0.85)'],
    ['bg_color = Color(0.87, 0.9, 0.8, 1)', 'bg_color = Color(0.22, 0.26, 0.25, 0.9)'],
    ['border_color = Color(0.314, 0.514, 0.365, 0.55)', 'border_color = Color(0.157, 0.188, 0.18, 0.8)'],
    // Ink font & icon colors
    ['Color(0.153, 0.31, 0.224, 1)', 'Color(0.157, 0.188, 0.18, 1)'],
    ['Color(0.11, 0.267, 0.18, 1)', 'Color(0.11, 0.135, 0.13, 1)'],
    ['Color(1, 0.984, 0.902, 1)', 'Color(0.961, 0.902, 0.816, 1)'],
    ['Color(0.23, 0.13, 0.075, 1)', 'Color(0.157, 0.188, 0.18, 1)'],
    ['Color(0.19, 0.105, 0.06, 1)', 'Color(0.11, 0.135, 0.13, 1)'],
    ['Color(0.36, 0.47, 0.39, 0.9)', 'Color(0.36, 0.42, 0.4, 0.9)'],
    ['Color(0.36, 0.47, 0.39, 0.55)', 'Color(0.43, 0.46, 0.45, 0.6)'],
    ['Color(0.36, 0.47, 0.39, 0.7)', 'Color(0.43, 0.46, 0.45, 0.75)'],
  ];

  for (const [from, to] of styleReplacements) {
    text = text.split(from).join(to);
  }
  fs.writeFileSync(themePath, text, 'utf8');
  console.log('Updated UI/Theme/GardenTheme.tres');
}

function updateUiScenes() {
  const uiFiles = [
    'Scenes/Dialogue/DialogueOverlay.tscn',
    'Scenes/UI/LevelHUD.tscn',
    'Scenes/UI/LevelCard.tscn',
    'Scenes/UI/LevelSelect.tscn',
    'Scenes/UI/LoadingScreen.tscn',
  ];

  const colorMap = [
    ['Color(0.153, 0.31, 0.224, 1)', 'Color(0.157, 0.188, 0.18, 1)'],
    ['Color(0.14, 0.33, 0.22, 1)', 'Color(0.157, 0.188, 0.18, 1)'],
    ['Color(0.32, 0.48, 0.37, 1)', 'Color(0.35, 0.42, 0.4, 1)'],
    ['Color(0.38, 0.52, 0.42, 1)', 'Color(0.38, 0.44, 0.42, 1)'],
    ['Color(0.24, 0.42, 0.3, 1)', 'Color(0.28, 0.36, 0.34, 1)'],
    ['Color(0.302, 0.471, 0.349, 0.82)', 'Color(0.28, 0.36, 0.34, 0.85)'],
    ['Color(1, 0.984, 0.902, 1)', 'Color(0.961, 0.902, 0.816, 1)'],
    ['Color(0.84, 0.42, 0.24, 1)', 'Color(0.851, 0.333, 0.212, 1)'],
  ];

  for (const rel of uiFiles) {
    const full = path.join(ROOT, rel);
    let text = fs.readFileSync(full, 'utf8');
    let orig = text;
    for (const [from, to] of colorMap) {
      text = text.split(from).join(to);
    }
    if (rel === 'Scenes/Dialogue/DialogueOverlay.tscn') {
      text = text.replace(
        'text = "▼"\n',
        'text = "▼"\n'
      );
      // Give ContinueHint cyan tint instead of vermilion while keeping Name vermilion
      text = text.replace(
        /(\[node name="ContinueHint"[\s\S]*?theme_override_colors\/font_color = )Color\([^)]+\)/,
        '$1Color(0.271, 0.847, 0.91, 1)'
      );
    }
    if (text !== orig) {
      fs.writeFileSync(full, text, 'utf8');
      console.log(`Updated UI scene: ${rel}`);
    }
  }
}

updateTheme();
updateUiScenes();
