<p align="center"><img src="docs/icon.png" width="128" alt=""></p>

# Nextcloud2Immich

Kleine macOS-App, die einen Ordner samt Unterordnern zu [Immich](https://immich.app) überträgt und dabei **pro Ordner ein Album** anlegt. Immich kennt keine Unterordner in Alben, deshalb kann der Ordnerpfad in den Albumnamen wandern:

```
Urlaub/Italien/Rom/IMG_0001.jpg  →  Album „Urlaub - Italien - Rom“
```

- **Quelle:** ein oder mehrere Nextcloud-Ordner direkt per WebDAV (App-Passwort, Häkchen im Ordner-Browser) oder Ordner vom Mac per Drag & Drop / Mehrfachauswahl. Jeder gewählte Ordner zählt als eigener oberster Ordner
- **Ziel:** Immich ausschließlich über die offizielle API (API-Schlüssel)
- Nur Fotos und Videos (auch RAW), alles andere wird ignoriert; `.xmp`-Begleitdateien werden mitgeschickt
- Vorschau vor dem Start: Alben an- und abwählen, umbenennen, „neu“ oder „wird ergänzt“
- Duplikate erkennt Immich per SHA-1; vorhandene Fotos werden nicht erneut hochgeladen, aber trotzdem ins Album gelegt
- Bestehende Alben gleichen Namens werden ergänzt statt doppelt angelegt
- Fortschritt mit Prozent, Geschwindigkeit, Restzeit, laufenden Dateien und Albumstand; Pause, Abbrechen, Fehlgeschlagene erneut versuchen
- Merkt sich übertragene Dateien, damit ein zweiter Lauf nicht alles neu herunterlädt
- Originale bleiben immer unverändert
- Aktualisiert sich selbst (GitHub-Release `latest`)

## Installation

1. [Nextcloud2Immich.pkg](https://github.com/robinvonmises/nextcloud2immich/releases/download/latest/Nextcloud2Immich.pkg) laden und doppelklicken.
2. Falls macOS den Installer blockiert: Systemeinstellungen → Datenschutz & Sicherheit → „Trotzdem öffnen“, dann den Installer durchklicken.
3. Die App liegt danach in „Programme“ und aktualisiert sich selbst.

Warum ein Installer statt DMG? Die App ist nicht von Apple notarisiert (kein Entwicklerkonto). Per Browser geladene, nicht notarisierte Apps bleiben auf macOS 26/27 manchmal dauerhaft beim Start hängen (Icon hüpft im Dock). Vom Installer eingerichtete Apps sind davon nicht betroffen.

Notlösung für eine schon hängende App (Terminal):
```
curl -fsSL https://raw.githubusercontent.com/robinvonmises/nextcloud2immich/main/scripts/install.sh | bash
```

Beim ersten Start in den Einstellungen eintragen:
   - **Nextcloud:** Server, Benutzer, App-Passwort (Persönliche Einstellungen → Sicherheit)
   - **Immich:** Adresse (z. B. `http://192.168.178.x:2283`) und API-Schlüssel (Kontoeinstellungen → API-Schlüssel; Rechte `asset.upload`, `album.create`, `album.read`, `albumAsset.create` oder „Alle“)

## Albumnamen

| Einstellung | `Urlaub/Italien/Rom/a.jpg` | `Urlaub/b.jpg` |
|---|---|---|
| Ganzer Pfad, oberster Ordner mit | Urlaub - Italien - Rom | Urlaub |
| Ganzer Pfad, ohne obersten Ordner | Italien - Rom | Urlaub |
| Nur Ordnername | Rom | Urlaub |
| Ein Album | Urlaub | Urlaub |

Das Trennzeichen ist einstellbar.

## Technik

- Swift Package (SwiftUI), macOS 13+, Universal-Binary, keine Abhängigkeiten
- Nextcloud: `PROPFIND` (Depth 1, rekursiv), Downloads in einen temporären Ordner
- Immich: `POST /api/assets/bulk-upload-check` (SHA-1), `POST /api/assets` (multipart, aus Datei gestreamt), `GET/POST /api/albums`, `PUT /api/albums/{id}/assets`; für Immich < 3 werden zusätzlich `deviceAssetId`/`deviceId` gesendet
- Zugangsdaten in `~/Library/Application Support/Nextcloud2Immich/` (Dateien mit Rechten 600), Verlauf in `history.json`
- Build: GitHub Actions bei jedem Push auf `main` → Release `latest` (+ `vX.Y.Z` pro Version). Signatur mit dem Repo-Secret `MACOS_SIGNING_P12`, sonst ad-hoc.
