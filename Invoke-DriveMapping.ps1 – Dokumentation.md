# Invoke-DriveMapping.ps1 – Dokumentation

Nov 27, 2026 · @Marco Wende

## Überblick

`Invoke-DriveMapping.ps1` verbindet Netzlaufwerke für den angemeldeten Benutzer und ersetzt das [Intune Network Drive Mapping Tool](https://github.com/Weatherlights/Intune-Network-Drive-Mapping-Tool) ohne Store-App. Die Laufwerke kommen aus einem eigenen Registry-Key, den je Laufwerk ein Intune-Plattformskript schreibt. Diese Plattformskripte werden mit `DriveMapping-Generator.html` erzeugt. Den alten Key des Original-Tools (`weatherlights.com`) und das ADMX-Profil verwendet das Skript nicht mehr.

- Liest die Konfiguration aus `HKCU\Software\DriveMapping`, sonst aus einer Liste im Skript.
- Prüft vor jedem Verbinden, ob der Server auf Port 445 erreichbar ist, und versucht es sonst erneut.
- Verbindet über `WScript.Network.MapNetworkDrive`, dieselbe Windows-API (`WNetAddConnection2`) wie das Original.
- Läuft als geplante Aufgabe bei Anmeldung und bei jeder neuen Netzwerkverbindung, zum Beispiel VPN oder WLAN-Wechsel.
- Ändert nur die konfigurierten Laufwerksbuchstaben. `Invoke-DriveMapping.ps1` selbst schreibt und löscht keine Registry-Werte; das macht nur das Plattformskript.

## Voraussetzungen

- Windows 10 21H2 oder neuer bzw. Windows 11. Ältere Versionen kennen `conhost.exe --headless` nicht; dann blitzt beim Start kurz ein Fenster auf.
- Windows PowerShell 5.1 (im System enthalten).
- Gerät in Intune verwaltet; `Invoke-DriveMapping.ps1` wird als Win32-App im Systemkontext installiert, die Laufwerks-Plattformskripte laufen im Benutzerkontext.
- Ausgehend TCP 445 zum Dateiserver, bei Bedarf über VPN.
- Das Original-Tool sollte deinstalliert sein, sonst verbinden beide dieselben Laufwerke.

## Konfiguration

Das Skript sucht die Laufwerkszuordnungen in dieser Reihenfolge und nimmt die erste Quelle, die existiert.

| Reihenfolge | Quelle | Format |
| --- | --- | --- |
| 1 | `HKCU\Software\DriveMapping\Drives\<Buchstabe>` | Unterschlüssel je Laufwerk mit dem Wert `Path` (REG_SZ) |
| 2 | `$FallbackMappings` im Skript | `@{ Letter = 'H'; Path = '\\fileserver\home$\%USERNAME%' }` |

Umgebungsvariablen im Pfad wie `%USERNAME%` werden beim Verbinden aufgelöst. Diese Werte unter `HKCU\Software\DriveMapping` steuern das Verhalten. Der Generator schreibt sie nicht; ohne Eintrag gelten die Standardwerte. Abweichende Werte lassen sich bei Bedarf von Hand oder per eigenem Skript setzen.

| Wert | Typ | Standard | Wirkung |
| --- | --- | --- | --- |
| `Enabled` | DWORD | nicht gesetzt = aktiv | `0` schaltet das Skript ab |
| `MapPersistent` | DWORD | `0` | `1` = Verbindung bleibt über Abmeldung hinaus gespeichert |
| `RetryCount` | DWORD | `10` | Versuche, bis der Server erreichbar ist |
| `RetryDelaySec` | DWORD | `6` | Sekunden zwischen den Versuchen |
| `Drives\<X>\ConfigGenerated` | REG_SZ | – | Zeitstempel des Plattformskripts, das dieses Laufwerk geschrieben hat, nur zur Kontrolle |

Im Skript selbst lassen sich anpassen: `$TaskName`, `$InstallDir` (`C:\ProgramData\DriveMapping`) und `$LogFile`.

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

Wird ein Laufwerk nicht mehr gebraucht, reicht es nicht, das Plattformskript in Intune zu löschen; der Registry-Eintrag bleibt dann bestehen. Stattdessen ein Entfernen-Skript für diesen Buchstaben an dieselbe Gruppe verteilen.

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
    B -- nein --> C[Laufwerke aus HKCU\Software\DriveMapping\Drives lesen]
    C --> D{Buchstabe schon mit diesem Pfad verbunden?}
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

Das Skript arbeitet alle Laufwerke pro Durchlauf ab und wiederholt nur die noch offenen. Ist `Enabled = 0` gesetzt oder keine Zuordnung vorhanden, endet es sofort mit Exit 0. Ist der Buchstabe durch ein lokales Laufwerk belegt, wird er mit einem Fehler im Log übersprungen.

## Logging und Fehlersuche

Das Log liegt pro Benutzer unter `%LOCALAPPDATA%\DriveMapping\DriveMapping.log` und wird ab 1 MB nach `DriveMapping.log.old` rotiert. Jede Zeile trägt Zeitstempel und Stufe (INFO, WARN, ERROR).

| Exit-Code | Bedeutung |
| --- | --- |
| 0 | Alle Laufwerke verbunden, oder nichts zu tun (`Enabled = 0`, keine Zuordnungen) |
| 1 | Mindestens ein Laufwerk nach allen Versuchen nicht verbunden |

| Log-Meldung | Ursache | Abhilfe |
| --- | --- | --- |
| `Keine Laufwerkszuordnungen konfiguriert` | Kein Key `HKCU\Software\DriveMapping\Drives` und leere Fallback-Liste | Plattformskript dem Benutzer zuweisen, Intune-Sync abwarten |
| `(445) nicht erreichbar` | Kein Netz, VPN noch nicht verbunden, Firewall | Der Netzwerk-Auslöser startet das Skript nach dem VPN-Aufbau erneut |
| `durch ein lokales Laufwerk belegt` | Buchstabe von USB-Stick, Kartenleser oder Partition belegt | Anderen Buchstaben wählen |
| `Fehler beim Verbinden …` | Rechte, falscher Pfad, Anmeldedaten | Pfad im Explorer testen, Fehlertext prüfen |

Nützliche Prüfungen:

- Aufgabe manuell starten: `Start-ScheduledTask -TaskName 'Network Drive Mapping'`
- Letztes Ergebnis: `Get-ScheduledTaskInfo -TaskName 'Network Drive Mapping'`
- Konfiguration ansehen: `Get-ItemProperty 'HKCU:\Software\DriveMapping'; Get-ChildItem 'HKCU:\Software\DriveMapping\Drives' | Get-ItemProperty`
- Ergebnis des Plattformskripts: `C:\ProgramData\Microsoft\IntuneManagementExtension\Logs\IntuneManagementExtension.log`
- Interaktiv testen: `powershell.exe -ExecutionPolicy Bypass -File C:\ProgramData\DriveMapping\Invoke-DriveMapping.ps1`

## Sicherheit, Unterschiede und Grenzen

**Sicherheit**

- Es werden keine Anmeldedaten gespeichert. Die Verbindung nutzt die Windows-Anmeldung des Benutzers (Kerberos/SSO); Freigaben mit eigenem Benutzer und Passwort werden nicht unterstützt.
- `HKCU\Software\DriveMapping` liegt nicht unter `Policies` und ist vom Benutzer änderbar. Er kann sich also eigene Laufwerke eintragen oder die Zuordnung mit `Enabled = 0` abschalten. Das bleibt bestehen: Ein Plattformskript läuft je Benutzer nur einmal und setzt danach nur seinen eigenen Buchstaben neu, wenn die Datei in Intune ersetzt wird.
- `Invoke-DriveMapping.ps1` schreibt und löscht keine Registry-Werte. Es trennt nur einen konfigurierten Buchstaben, der auf ein anderes Ziel zeigt; fremde Laufwerke bleiben unberührt.
- `C:\ProgramData\DriveMapping` erbt die Standardrechte; Benutzer können dort lesen, aber nicht schreiben.

**Unterschiede zum Original**

| Thema | Original-Tool | Skript |
| --- | --- | --- |
| Verteilung | MSIX aus dem Store | Win32-App |
| Konfiguration | ADMX-Profil, `HKCU\Software\Policies\weatherlights.com\…` | Generiertes Plattformskript, `HKCU\Software\DriveMapping` |
| Start | MSIX-Autostart, Dauerprozess | Geplante Aufgabe bei Anmeldung und Netzwechsel |
| Wiederholung | Schleife mit `RefreshInterval` | Nur bei Auslöser, sonst kein laufender Prozess |
| Updates | Selbst über den Store | Über neue Version der Win32-App |
| `RefreshInterval`, `UpdateInterval`, `NetworkTestEnabled` | ausgewertet | entfallen |

**Grenzen**

- Kein regelmäßiges Nachprüfen ohne Auslöser. Bei Bedarf der Aufgabe einen Zeitauslöser hinzufügen, etwa alle 30 Minuten.
- Der Erreichbarkeitstest prüft nur TCP 445, keine Freigaberechte.
- Die erste Version mit ADMX-Konfiguration wurde am 25.11.2026 auf einem Testgerät erfolgreich getestet. Der aktuelle Stand mit `HKCU\Software\DriveMapping` und den generierten Plattformskripten ist bisher nur mit nachgebildeter Registry getestet. Vor dem breiten Rollout auf einem Testgerät prüfen und zuerst an eine Pilotgruppe verteilen.
