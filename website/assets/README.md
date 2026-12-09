# Website Assets

Assets for the Kyi Mal landing page.

---

## Files

| File | Size | Source |
|---|---|---|
| `main_logo.webp` | 256×256 | From `resources/logo/kyimal-icon.png` |
| `favicon.png` | 64×64 | From `resources/logo/kyimal-icon.png` |
| `hero-screenshot.webp` | 1200×1200 | From `resources/screenshots/hero_screenshot.jpeg` |

All visual assets use the Kyi Mal icon supplied for this project.

---

## Regenerate the icons

```bash
sips -z 256 256 resources/logo/kyimal-icon.png --out website/assets/main_logo.webp
sips -z 64 64 resources/logo/kyimal-icon.png --out website/assets/favicon.png
```

`website/index.html` already references `./assets/main_logo.webp` and `./assets/favicon.png`.
