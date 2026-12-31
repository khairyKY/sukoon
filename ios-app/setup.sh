#!/usr/bin/env bash
# Run in ios-app/ after `npx cap add ios`: Sukoon's icon, a plain launch screen, the version.
set -euo pipefail
node - <<'JS'
const sharp = require('sharp'), fs = require('fs')
const assets = 'ios/App/App/Assets.xcassets', icon = `${assets}/AppIcon.appiconset/AppIcon-512@2x.png`, splash = `${assets}/Splash.imageset`
if (!fs.existsSync(icon)) throw new Error('the icon slot moved in the Capacitor template')
;(async () => { // iOS rounds the corners itself and refuses transparency
  await sharp('../docs/images/sukoon-mark.svg', { density: 720 }).resize(1024, 1024).flatten({ background: '#1E2B26' }).png().toFile(icon)
  for (const f of fs.readdirSync(splash).filter((f) => f.endsWith('.png')))
    await sharp({ create: { width: 2732, height: 2732, channels: 3, background: '#F4F1EA' } }).png().toFile(`${splash}/${f}`)
})().catch((e) => { console.error(e); process.exit(1) })
JS
if [ "$(uname)" = Darwin ]; then sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $1;/" ios/App/App.xcodeproj/project.pbxproj; fi
