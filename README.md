# NetworkMappingTool

Netzlaufwerke für Intune-verwaltete Windows-Geräte verbinden, ohne Store-App. Ersatz für das Intune Network Drive Mapping Tool von Weatherlights.

| Datei | Zweck |
| --- | --- |
| `Invoke-DriveMapping.ps1` | Verbindet die Laufwerke aus `HKCU\Software\Policies\DriveMapping` (ADMX) und `HKCU\Software\DriveMapping` (Plattformskripte). Wird mit `-Install` als Win32-App installiert und läuft dann als geplante Aufgabe bei Anmeldung und Netzwerkänderung. |
| `DriveMapping-Generator.html` | Erzeugt im Browser ein Intune-Plattformskript, das ein einzelnes Laufwerk in die Registry schreibt oder entfernt. |
| `ADMX/` | Alternative zum Generator: ADMX-Vorlage mit einer Richtlinie je Laufwerksbuchstabe, ADML in Englisch und Deutsch, für Intune-Import oder Gruppenrichtlinie. |
| `docs/DriveMapping-Dokumentation.html`, `.pdf` | Die Dokumentation als HTML und PDF. Neu erzeugen nach Änderungen an der Markdown-Datei: `python3 docs/build-docs.py` (braucht Google Chrome). |
| `Invoke-DriveMapping.ps1 – Dokumentation.md` | Ausführliche Dokumentation: Konfiguration, Bereitstellung über Intune, Fehlersuche. |

## Kurzablauf

1. `Invoke-DriveMapping.ps1 -Install` als Win32-App (Systemkontext) an die Geräte verteilen.
2. Laufwerke konfigurieren, entweder
   - je Laufwerk mit `DriveMapping-Generator.html` ein Plattformskript erzeugen und in Intune im Benutzerkontext an die passende Benutzergruppe zuweisen, oder
   - `ADMX/DriveMapping.admx` mit `ADMX/en-US/DriveMapping.adml` in Intune importieren und je Laufwerk ein Profil an die passende Benutzergruppe zuweisen.

Powered by WENDE.IT · Marco Wende
