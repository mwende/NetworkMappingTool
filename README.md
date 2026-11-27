# NetworkMappingTool

Netzlaufwerke für Intune-verwaltete Windows-Geräte verbinden, ohne Store-App. Ersatz für das Intune Network Drive Mapping Tool von Weatherlights.

| Datei | Zweck |
| --- | --- |
| `Invoke-DriveMapping.ps1` | Verbindet die Laufwerke aus `HKCU\Software\DriveMapping`. Wird mit `-Install` als Win32-App installiert und läuft dann als geplante Aufgabe bei Anmeldung und Netzwerkänderung. |
| `DriveMapping-Generator.html` | Erzeugt im Browser ein Intune-Plattformskript, das ein einzelnes Laufwerk in die Registry schreibt oder entfernt. |
| `Invoke-DriveMapping.ps1 – Dokumentation.md` | Ausführliche Dokumentation: Konfiguration, Bereitstellung über Intune, Fehlersuche. |

## Kurzablauf

1. `Invoke-DriveMapping.ps1 -Install` als Win32-App (Systemkontext) an die Geräte verteilen.
2. Je Laufwerk mit `DriveMapping-Generator.html` ein Plattformskript erzeugen.
3. Das Plattformskript in Intune im Benutzerkontext an die passende Benutzergruppe zuweisen.

Powered by WENDE.IT · Marco Wende
