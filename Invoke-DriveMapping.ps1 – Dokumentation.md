# Invoke-DriveMapping.ps1 – Dokumentation

4. Dezember 2026 · @Marco Wende

## Überblick

`Invoke-DriveMapping.ps1` verbindet Netzlaufwerke für den angemeldeten Benutzer und ersetzt das [Intune Network Drive Mapping Tool](https://github.com/Weatherlights/Intune-Network-Drive-Mapping-Tool) ohne Store-App. Die Laufwerke werden auf einem von zwei Wegen konfiguriert, die sich auch kombinieren lassen:

- **Plattformskripte**, je Laufwerk eines, erzeugt mit `DriveMapping-Generator.html`. Sie schreiben nach `HKCU\Software\DriveMapping`.
- **ADMX-Vorlage** `ADMX\DriveMapping.admx` mit einer Richtlinie je Laufwerksbuchstabe. Sie schreibt nach `HKCU\Software\Policies\DriveMapping`.

Den alten Key des Original-Tools (`weatherlights.com`) und dessen ADMX verwendet das Skript nicht mehr.

- Liest die Konfiguration aus `HKCU\Software\Policies\DriveMapping` und `HKCU\Software\DriveMapping`, sonst aus einer Liste im Skript.
- Prüft vor jedem Verbinden, ob der Server auf Port 445 erreichbar ist, und versucht es sonst erneut.
- Verbindet über `WScript.Network.MapNetworkDrive`, dieselbe Windows-API (`WNetAddConnection2`) wie das Original.
- Läuft als geplante Aufgabe bei Anmeldung und bei jeder neuen Netzwerkverbindung, zum Beispiel VPN oder WLAN-Wechsel.
- Ändert nur die konfigurierten Laufwerksbuchstaben. `Invoke-DriveMapping.ps1` selbst schreibt und löscht keine Registry-Werte; das machen Plattformskript bzw. Richtlinie.
- Trennt Laufwerke, die es selbst verbunden hat und die nicht mehr konfiguriert sind (siehe „Entfernte Laufwerke trennen“).

## Voraussetzungen

- Windows 10 21H2 oder neuer bzw. Windows 11. Ältere Versionen kennen `conhost.exe --headless` nicht; dann blitzt beim Start kurz ein Fenster auf.
- Windows PowerShell 5.1 (im System enthalten).
- Gerät in Intune verwaltet; `Invoke-DriveMapping.ps1` wird als Win32-App im Systemkontext installiert, die Laufwerks-Plattformskripte laufen im Benutzerkontext.
- Ausgehend TCP 445 zum Dateiserver, bei Bedarf über VPN.
- Das Original-Tool sollte deinstalliert sein, sonst verbinden beide dieselben Laufwerke.

## Konfiguration

Das Skript liest zwei Quellen mit gleichem Aufbau und führt die Laufwerke zusammen. Bei gleichem Buchstaben gewinnt die ADMX-Richtlinie. Nur wenn beide Quellen kein Laufwerk liefern, nimmt es die Liste im Skript.

| Quelle | Geschrieben von | Format |
| --- | --- | --- |
| `HKCU\Software\Policies\DriveMapping\Drives\<Buchstabe>` | ADMX-Vorlage (Intune oder Gruppenrichtlinie) | Unterschlüssel je Laufwerk mit dem Wert `Path` (REG_SZ) |
| `HKCU\Software\DriveMapping\Drives\<Buchstabe>` | Plattformskript aus dem Generator | wie oben |
| `$FallbackMappings` im Skript | von Hand | `@{ Letter = 'H'; Path = '\\fileserver\home$\%USERNAME%' }` |

Umgebungsvariablen im Pfad wie `%USERNAME%` werden beim Verbinden aufgelöst. Diese Werte steuern das Verhalten. Das Skript sucht sie zuerst unter `HKCU\Software\Policies\DriveMapping`, dann unter `HKCU\Software\DriveMapping`, sonst gilt der Standardwert. Setzen lassen sie sich mit der ADMX-Richtlinie „Allgemeine Einstellungen“; der Generator schreibt sie nicht.

| Wert | Typ | Standard | Wirkung |
| --- | --- | --- | --- |
| `Enabled` | DWORD | nicht gesetzt = aktiv | `0` schaltet das Skript ab |
| `MapPersistent` | DWORD | `0` | `1` = Verbindung bleibt über Abmeldung hinaus gespeichert |
| `RetryCount` | DWORD | `10` | Versuche, bis der Server erreichbar ist |
| `RetryDelaySec` | DWORD | `6` | Sekunden zwischen den Versuchen |
| `Drives\<X>\ConfigGenerated` | REG_SZ | – | Zeitstempel des Plattformskripts, das dieses Laufwerk geschrieben hat, nur zur Kontrolle |

Im Skript selbst lassen sich anpassen: `$TaskName`, `$InstallDir` (`C:\ProgramData\DriveMapping`), `$LogFile` und `$LogMaxKB` (Höchstgröße des Logs, Standard 256 KB).

### Plattformskript erzeugen

Jedes Plattformskript konfiguriert genau **ein** Laufwerk. So lassen sich die Zuordnungen getrennt verschiedenen Benutzergruppen zuweisen, z. B. `S:` für den Vertrieb und `T:` für die Technik.

1. `DriveMapping-Generator.html` im Browser öffnen. Die Seite läuft offline und sendet nichts.
2. Aktion wählen: **Laufwerk hinzufügen / ändern** oder **Laufwerk entfernen**.
3. Buchstabe und UNC-Pfad eintragen. Die Anmeldung an der Freigabe läuft immer mit den Windows-Anmeldedaten des Benutzers (Kerberos/SSO).
4. **Herunterladen** speichert `DriveMapping-<Buchstabe>.ps1` bzw. `DriveMapping-<Buchstabe>-entfernen.ps1` als UTF-8 mit BOM, damit Windows PowerShell 5.1 Umlaute richtig liest.
5. Für spätere Änderungen das Skript mit **Vorhandenes Skript laden …** wieder öffnen. Die Konfiguration steht als Zeile `# Generator-Config:` im Skript.

| Aktion | Was das Skript tut |
| --- | --- |
| Hinzufügen / ändern | Prüft die Konfiguration des Buchstabens (siehe unten) und schreibt sie bei Bedarf. Verbunden wird durch die geplante Aufgabe von `Invoke-DriveMapping.ps1`. Andere Laufwerke bleiben unberührt. |
| Entfernen | Löscht `Drives\<Buchstabe>` und trennt das Laufwerk, wenn es noch auf den Pfad zeigt. Ohne Pfad im Generator nimmt es den Pfad aus der Registry. |

Das Hinzufügen-Skript prüft, ob die Zuordnung schon besteht. Das Verbinden übernimmt die geplante Aufgabe von `Invoke-DriveMapping.ps1` bei der nächsten Anmeldung oder Netzwerkänderung:

| Lage beim Benutzer | Plattformskript (`Drives\<Buchstabe>`) | Invoke-DriveMapping.ps1 |
| --- | --- | --- |
| Buchstabe nicht vorhanden | schreibt den Pfad | verbindet |
| Gleicher Pfad | lässt den Eintrag unverändert | lässt eine bestehende Verbindung stehen |
| Anderer Pfad | überschreibt den Pfad | trennt die alte Verbindung, verbindet neu |
| Buchstabe durch lokales Laufwerk belegt | schreibt den Pfad | überspringt, Eintrag im Log |

Der Vergleich ignoriert Groß-/Kleinschreibung und einen abschließenden `\`. Ein neues Laufwerk erscheint also nicht sofort nach dem Plattformskript, sondern beim nächsten Auslöser. Sofort verbinden lässt es sich über die Startmenü-Verknüpfung „Netzlaufwerke verbinden“ oder mit `Start-ScheduledTask -TaskName 'Network Drive Mapping'`.

Wird ein Laufwerk nicht mehr gebraucht, reicht es nicht, das Plattformskript in Intune zu löschen; der Registry-Eintrag bleibt dann bestehen und das Laufwerk wird weiter verbunden. Stattdessen ein Entfernen-Skript für diesen Buchstaben an dieselbe Gruppe verteilen.

### Alternative: ADMX-Vorlage

Statt mit Plattformskripten lassen sich die Laufwerke als Richtlinie konfigurieren, in Intune als importierte administrative Vorlage oder lokal bzw. in der Domäne per Gruppenrichtlinie.

| Datei | Inhalt |
| --- | --- |
| `ADMX\DriveMapping.admx` | Richtlinien (Benutzerkonfiguration) |
| `ADMX\en-US\DriveMapping.adml` | Texte Englisch, für den Intune-Import Pflicht |
| `ADMX\de-DE\DriveMapping.adml` | Texte Deutsch, für Gruppenrichtlinien-Editor auf deutschem Windows |

Die Richtlinien stehen unter **Benutzerkonfiguration › Administrative Vorlagen › Netzlaufwerke (DriveMapping)**:

| Richtlinie | Wirkung |
| --- | --- |
| Allgemeine Einstellungen | Aktiviert: `Enabled = 1` und die Optionen dauerhaft speichern, Versuche, Wartezeit. Deaktiviert: `Enabled = 0`, es werden keine Laufwerke verbunden. |
| Laufwerke › Laufwerk D: … Z: | Aktiviert: UNC-Pfad für diesen Buchstaben. Deaktiviert oder nicht konfiguriert: Buchstabe wird von dieser Richtlinie nicht verbunden. |

Weil jeder Buchstabe eine eigene Richtlinie ist, kann jedes Intune-Profil andere Laufwerke an andere Gruppen verteilen, z. B. ein Profil „Laufwerk S: Vertrieb“ für die Vertriebsgruppe. Zwei Profile, die denselben Buchstaben für denselben Benutzer setzen, führen in Intune zu einem Konflikt.

**Import in Intune:** Geräte › Konfiguration › Importieren von ADMX. Zuerst `DriveMapping.admx` mit `en-US\DriveMapping.adml` hochladen; die Vorlage braucht keine weiteren ADMX-Dateien. Danach ein Profil anlegen (Windows 10 und höher › Vorlagen › Importierte administrative Vorlagen), die gewünschten Richtlinien setzen und einer Benutzergruppe zuweisen. Intune zeigt die englischen Texte.

**Gruppenrichtlinie:** `DriveMapping.admx` nach `PolicyDefinitions` kopieren (lokal `C:\Windows\PolicyDefinitions` oder im Central Store `\\<domäne>\SYSVOL\<domäne>\Policies\PolicyDefinitions`), die ADML-Dateien in die passenden Sprachordner.

Unterschiede zu den Plattformskripten:

| Thema | Plattformskript | ADMX-Vorlage |
| --- | --- | --- |
| Registry-Key | `HKCU\Software\DriveMapping` | `HKCU\Software\Policies\DriveMapping` |
| Vom Benutzer änderbar | ja | nein, nur lesbar |
| Laufwerk entfernen | eigenes Entfernen-Skript nötig | Richtlinie zurücknehmen; der Eintrag wird entfernt, das Laufwerk beim nächsten Lauf getrennt |
| Änderung ausrollen | Skriptdatei in Intune ersetzen | Wert im Profil ändern |
| Allgemeine Einstellungen | nicht vorgesehen | Richtlinie „Allgemeine Einstellungen“ |

Wird eine Laufwerksrichtlinie zurückgenommen, trennt `Invoke-DriveMapping.ps1` das Laufwerk beim nächsten Lauf, also bei der nächsten Anmeldung oder Netzwerkänderung.

## Bereitstellung über Intune

Empfohlen ist eine Win32-App, weil Intune dort Parameter, Erkennung und Deinstallation sauber abbildet.

| Feld | Wert |
| --- | --- |
| Installationsbefehl | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File Invoke-DriveMapping.ps1 -Install` |
| Deinstallationsbefehl | `powershell.exe -NoProfile -ExecutionPolicy Bypass -File Invoke-DriveMapping.ps1 -Uninstall` |
| Installationsverhalten | System |
| Erkennungsregel | Datei `C:\ProgramData\Microsoft\Windows\Start Menu\Programs\Netzlaufwerke verbinden.lnk` vorhanden |
| Zuweisung | Gerätegruppe |

Die Konfiguration der Laufwerke kommt über das generierte Plattformskript (Geräte › Skripts › Windows 10 und höher):

| Feld | Wert |
| --- | --- |
| Skriptdatei | die mit dem Generator erzeugte `.ps1` |
| Mit Anmeldeinformationen des Benutzers ausführen | Ja |
| Skriptsignaturprüfung erzwingen | Nein |
| In 64-Bit-PowerShell-Host ausführen | Ja |
| Zuweisung | Benutzergruppe, die dieses Laufwerk bekommen soll |

Ein Intune-Skript je Laufwerk anlegen, benannt z. B. „DriveMapping S: Vertrieb“. Intune führt ein Plattformskript je Benutzer nur einmal aus und bei einem Fehler bis zu dreimal erneut. Für eine Änderung im Generator ein neues Skript erzeugen und die Datei im bestehenden Intune-Skript ersetzen; danach läuft es erneut. Zwei Skripte für denselben Buchstaben an denselben Benutzer überschreiben sich gegenseitig.

Alternativ zu den Plattformskripten kommt die Konfiguration über die eigene ADMX-Vorlage (siehe „Alternative: ADMX-Vorlage“).

Beim Umstieg vom Original-Tool das ADMX-Profil (`weatherlights.com`) in Intune nicht mehr zuweisen.

`-Install` legt Folgendes an:

1. Kopie des Skripts nach `C:\ProgramData\DriveMapping\Invoke-DriveMapping.ps1`.
2. Geplante Aufgabe „Network Drive Mapping“ für die Gruppe Benutzer (SID `S-1-5-32-545`), ausgeführt im Kontext des angemeldeten Benutzers ohne erhöhte Rechte.
3. Auslöser: Anmeldung mit 15 Sekunden Verzögerung und Ereignis 10000 im Protokoll `Microsoft-Windows-NetworkProfile/Operational` mit 10 Sekunden Verzögerung.
4. Laufzeitgrenze 10 Minuten, keine parallelen Instanzen, Start auch im Akkubetrieb.
5. Startmenü-Verknüpfung „Netzlaufwerke verbinden“ für alle Benutzer unter `C:\ProgramData\Microsoft\Windows\Start Menu\Programs`. Sie startet das Skript im Benutzerkontext mit `-ShowResult`; nach dem Lauf zeigt ein Fenster, welche Laufwerke verbunden sind und welche nicht. Es schließt sich nach 30 Sekunden selbst.

`-Uninstall` entfernt Aufgabe, Startmenü-Verknüpfung und Ordner. Bereits verbundene Laufwerke bleiben bestehen, bis der Benutzer sich abmeldet (bei `MapPersistent = 1` dauerhaft).

## Ablauf zur Laufzeit

```mermaid
flowchart TD
    A([Auslöser: Anmeldung, Netzwerkänderung oder Verknüpfung]) --> B{Enabled = 0?}
    B -- ja --> Z([Ende, Exit 0])
    B -- nein --> C[Laufwerke aus Policies\DriveMapping und DriveMapping lesen, Richtlinie gewinnt]
    C --> X[nicht mehr konfigurierte, selbst verbundene Laufwerke trennen]
    X --> D{Buchstabe schon mit diesem Pfad verbunden?}
    D -- ja --> OK([fertig])
    D -- nein --> E{Server auf TCP 445 erreichbar?}
    E -- nein --> W[warten RetryDelaySec, bis RetryCount Versuche] --> D
    E -- ja --> F{Buchstabe mit anderem Pfad verbunden?}
    F -- ja --> G[alte Verbindung trennen] --> H[verbinden]
    F -- nein --> L{durch lokales Laufwerk belegt?}
    L -- ja --> S([überspringen, Fehler im Log])
    L -- nein --> H
    H --> OK
```

Das Skript trennt zuerst nicht mehr konfigurierte Laufwerke (siehe unten). Danach arbeitet es alle Laufwerke pro Durchlauf ab und wiederholt nur die noch offenen. Ist `Enabled = 0` gesetzt, endet es sofort mit Exit 0, ohne etwas zu trennen; ist keine Zuordnung vorhanden, endet es nach dem Trennen mit Exit 0. Ist der Buchstabe durch ein lokales Laufwerk belegt, wird er mit einem Fehler im Log übersprungen.

### Entfernte Laufwerke trennen

Welche Laufwerke das Skript verbunden hat, merkt es sich pro Benutzer in `%LOCALAPPDATA%\DriveMapping\Managed.json` (Buchstabe und aufgelöster Pfad). Bei jedem Lauf vergleicht es diese Liste mit der Konfiguration:

| Lage | Ergebnis |
| --- | --- |
| Buchstabe in der Liste, nicht mehr konfiguriert, noch mit dem gemerkten Pfad verbunden | wird getrennt (auch eine dauerhaft gespeicherte Verbindung) und aus der Liste entfernt |
| Buchstabe in der Liste, nicht mehr konfiguriert, inzwischen mit anderem Pfad oder gar nicht verbunden | wird nicht angefasst, nur aus der Liste entfernt |
| Trennen schlägt fehl, z. B. wegen geöffneter Dateien | bleibt in der Liste, der nächste Lauf versucht es erneut |
| Laufwerk, das der Benutzer selbst verbunden hat | steht nicht in der Liste und wird nie getrennt |
| Buchstabe weiter konfiguriert, Server gerade nicht erreichbar | bleibt in der Liste |

Bei `Enabled = 0` wird nichts getrennt. Laufwerke, die vor dieser Version verbunden wurden, stehen erst nach dem ersten Lauf in der Liste; nimmt man ihre Konfiguration schon vorher weg, werden sie nicht getrennt. Wer die Statusdatei löscht, schaltet das Trennen bis zum nächsten Verbinden ab.

## Logging und Fehlersuche

Das Log liegt pro Benutzer unter `%LOCALAPPDATA%\DriveMapping\DriveMapping.log` und ist auf 256 KB begrenzt (`$LogMaxKB` im Skript). Wird die Grenze überschritten, verwirft das Skript die ältere Hälfte der Zeilen; es gibt keine zweite Datei. Eine `DriveMapping.log.old` aus früheren Versionen wird beim nächsten Lauf gelöscht. Jede Zeile trägt Zeitstempel und Stufe (INFO, WARN, ERROR).

| Exit-Code | Bedeutung |
| --- | --- |
| 0 | Alle Laufwerke verbunden, oder nichts zu tun (`Enabled = 0`, keine Zuordnungen) |
| 1 | Mindestens ein Laufwerk nach allen Versuchen nicht verbunden |

| Log-Meldung | Ursache | Abhilfe |
| --- | --- | --- |
| `Keine Laufwerkszuordnungen konfiguriert` | Weder unter `HKCU\Software\Policies\DriveMapping\Drives` noch unter `HKCU\Software\DriveMapping\Drives` ein Laufwerk, Fallback-Liste leer | Plattformskript oder ADMX-Profil dem Benutzer zuweisen, Intune-Sync abwarten |
| `(445) nicht erreichbar` | Kein Netz, VPN noch nicht verbunden, Firewall | Der Netzwerk-Auslöser startet das Skript nach dem VPN-Aufbau erneut |
| `durch ein lokales Laufwerk belegt` | Buchstabe von USB-Stick, Kartenleser oder Partition belegt | Anderen Buchstaben wählen |
| `Fehler beim Verbinden …` | Rechte, falscher Pfad, Anmeldedaten | Pfad im Explorer testen, Fehlertext prüfen |
| `ist nicht mehr konfiguriert, getrennt` | Laufwerk aus Plattformskript bzw. Richtlinie entfernt | nichts, gewollt |
| `Trennen fehlgeschlagen` | Dateien auf dem Laufwerk geöffnet | nächster Lauf versucht es erneut |

Nützliche Prüfungen:

- Aufgabe manuell starten: `Start-ScheduledTask -TaskName 'Network Drive Mapping'`
- Letztes Ergebnis: `Get-ScheduledTaskInfo -TaskName 'Network Drive Mapping'`
- Konfiguration ansehen: `'HKCU:\Software\Policies\DriveMapping','HKCU:\Software\DriveMapping' | % { Get-ItemProperty $_ -EA 0; Get-ChildItem "$_\Drives" -EA 0 | Get-ItemProperty }`
- Ergebnis des Plattformskripts: `C:\ProgramData\Microsoft\IntuneManagementExtension\Logs\IntuneManagementExtension.log`
- Vom Skript verwaltete Laufwerke: `Get-Content "$env:LOCALAPPDATA\DriveMapping\Managed.json"`
- Interaktiv testen: `powershell.exe -ExecutionPolicy Bypass -File C:\ProgramData\DriveMapping\Invoke-DriveMapping.ps1`

## Sicherheit, Unterschiede und Grenzen

**Sicherheit**

- Es werden keine Anmeldedaten gespeichert. Die Verbindung nutzt die Windows-Anmeldung des Benutzers (Kerberos/SSO); Freigaben mit eigenem Benutzer und Passwort werden nicht unterstützt.
- `HKCU\Software\Policies\DriveMapping` (ADMX) kann der Benutzer nur lesen. Wer verhindern will, dass Benutzer Laufwerke oder Einstellungen ändern, nimmt die ADMX-Vorlage und setzt dort auch die allgemeinen Einstellungen.
- `HKCU\Software\DriveMapping` (Plattformskripte) liegt nicht unter `Policies` und ist vom Benutzer änderbar. Er kann sich also eigene Laufwerke eintragen oder die Zuordnung mit `Enabled = 0` abschalten. Das bleibt bestehen: Ein Plattformskript läuft je Benutzer nur einmal und setzt danach nur seinen eigenen Buchstaben neu, wenn die Datei in Intune ersetzt wird.
- `Invoke-DriveMapping.ps1` schreibt und löscht keine Registry-Werte. Es trennt nur einen konfigurierten Buchstaben, der auf ein anderes Ziel zeigt, und Laufwerke, die es selbst verbunden hat und die nicht mehr konfiguriert sind; vom Benutzer verbundene Laufwerke bleiben unberührt.
- `C:\ProgramData\DriveMapping` erbt die Standardrechte; Benutzer können dort lesen, aber nicht schreiben.

**Unterschiede zum Original**

| Thema | Original-Tool | Skript |
| --- | --- | --- |
| Verteilung | MSIX aus dem Store | Win32-App |
| Konfiguration | ADMX-Profil, `HKCU\Software\Policies\weatherlights.com\…` | Generierte Plattformskripte (`HKCU\Software\DriveMapping`) oder eigene ADMX (`HKCU\Software\Policies\DriveMapping`) |
| Start | MSIX-Autostart, Dauerprozess | Geplante Aufgabe bei Anmeldung und Netzwechsel |
| Wiederholung | Schleife mit `RefreshInterval` | Nur bei Auslöser, sonst kein laufender Prozess |
| Updates | Selbst über den Store | Über neue Version der Win32-App |
| `RefreshInterval`, `UpdateInterval`, `NetworkTestEnabled` | ausgewertet | entfallen |

**Grenzen**

- Kein regelmäßiges Nachprüfen ohne Auslöser. Bei Bedarf der Aufgabe einen Zeitauslöser hinzufügen, etwa alle 30 Minuten.
- Der Erreichbarkeitstest prüft nur TCP 445, keine Freigaberechte.
- Die erste Version mit ADMX-Konfiguration wurde am 25.11.2026 auf einem Testgerät erfolgreich getestet. Der aktuelle Stand mit `HKCU\Software\DriveMapping`, den generierten Plattformskripten und der ADMX-Vorlage ist bisher nur mit nachgebildeter Registry bzw. per XML-Prüfung getestet; die ADMX wurde noch nicht in Intune oder im Gruppenrichtlinien-Editor geladen. Vor dem breiten Rollout auf einem Testgerät prüfen und zuerst an eine Pilotgruppe verteilen.
