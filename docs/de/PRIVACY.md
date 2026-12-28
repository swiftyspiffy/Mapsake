# Datenschutzrichtlinie

<p align="center">
  <a href="../../PRIVACY.md">English</a> ·
  <a href="../bg/PRIVACY.md">Български</a> ·
  <strong>Deutsch</strong> ·
  <a href="../es/PRIVACY.md">Español</a> ·
  <a href="../fi/PRIVACY.md">Suomi</a> ·
  <a href="../fr/PRIVACY.md">Français</a> ·
  <a href="../it/PRIVACY.md">Italiano</a> ·
  <a href="../ja/PRIVACY.md">日本語</a> ·
  <a href="../ko/PRIVACY.md">한국어</a> ·
  <a href="../pt/PRIVACY.md">Português (Brasil)</a> ·
  <a href="../ru/PRIVACY.md">Русский</a> ·
  <a href="../uk/PRIVACY.md">Українська</a> ·
  <a href="../zh-Hans/PRIVACY.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="CONTRIBUTING.md">Mitwirken</a> · <a href="SECURITY.md">Sicherheit</a>
</p>

**Ihre Reisehistorie bleibt Ihnen gehört.**

Letzte Aktualisierung: 28. Dezember 2026 · [mapsake.app/privacy](https://mapsake.app/de/privacy)

**Die kürzeste Version:** Mapsake ist eine datenschutzorientierte App, die lokal arbeitet. Ihr autoritativer Reiseverlauf wird auf Ihrem Gerät und, falls verfügbar, in Ihrer privaten iCloud-Datenbank gespeichert. Optionale Funktionen zum Teilen, zur Rückmeldung, zur Anreicherung, zum Importieren und zum Zugriff auf Remote-KI sind deaktiviert oder werden vom Benutzer initiiert und werden im Folgenden beschrieben. Die App enthält keine Werbeanzeigen, erfordert kein Mapsake-Konto und verkauft Ihre Daten nicht.

## Was die App speichert und wo.

Alles, was Sie in der App erstellen - die Orte, die Sie als **besucht**, **gelebt**, oder **nächste**, zusammen mit Daten, Notizen, Reisen, Einstellungen und importierten Daten wird lokal auf Ihrem Gerät gespeichert. Wenn iCloud verfügbar ist, synchronisiert Mapsake auch unterstützte Datensätze über Ihre private CloudKit-Datenbank, sodass Ihre Apple-Geräte die gleichen Daten verwenden können. Apple verarbeitet diese Daten gemäß den Richtlinien von Apple.

Mapsake führt keine unverschlüsselte Datenbank von Entwicklern, die die Reisehistorie jedes Benutzers enthält. Geräteanmeldeinformationen und Sicherheitseinstellungen werden mit der Apple-Plattformspeicherung wie Keychain und UserDefaults gespeichert. Ihr Gerät und iCloud sind die autoritativen Quellen, es sei denn, Sie verwenden absichtlich eine der optionalen Freigabe- oder Dienstfunktionen, die unten beschrieben sind.

## Fotos und Standort.

Wenn Sie Orte aus Ihrer Fotobibliothek importieren, liest die App die mit Ihren Fotos gespeicherten Standortinformationen, um herauszufinden, wo sie aufgenommen wurden. Dies geschieht **auf Ihrem Gerät**. Wir erhalten niemals Ihre Fotos oder deren Standorte. Die Umwandlung dieser Standorte in Ortsnamen kann die eigenen Dienste von Apple unter den Datenschutzbestimmungen von Apple verwenden.

## Optionale Bewegungsprotokolle

Ab Mapsake 1.15 können Sie die Bewegung separat auf Ihrem iPhone oder Ihrer Apple Watch aktivieren. Mit Ihrer Standortberechtigung werden präzise Standortdaten, Routen, Stopps, Zeitstempel, Genauigkeit und unterstützte Bewegungsinformationen oder Schrittdaten aufgezeichnet, auch wenn die App im Hintergrund ausgeführt wird. Die Aufzeichnung ist deaktiviert, bis Sie sie aktivieren. Sie können sie pausieren und die Aufnahmequalität sowie die Speicheraufbewahrungsdauer steuern.

Bewegungsprotokolle und private Ortsnamen werden auf Ihrem Gerät gespeichert und synchronisieren sich über Ihre bestehende private iCloud-Datenbank, sofern verfügbar. Aufnahmen werden auf das gekoppelte iPhone übertragen und bleiben auf der Apple Watch, bis das Telefon eine dauerhafte Speicherung bestätigt. Mapsake sendet diese Routen oder privaten Namen nur dann an die Server des Entwicklers, wenn Sie ausdrücklich ausführliche Movement-Daten an Feedback anhängen. Sie werden nicht mit Freunden, öffentlichen Karten, Widgets oder dem Remote-KI-Zugriff geteilt. Maps verwendet Apple-Dienste gemäß den Bedingungen von Apple; Bewegung ermittelt Stadtbezeichnungen aus mitgelieferten geografischen Daten.

Wenn Sie automatische Atlas-Besuche wählen, können aussagekräftige Stopps automatisch erstellte Orteinträge hinzufügen oder verlängern. Diese Atlas-Einträge übernehmen Ihre bestehenden Datenschutzeinstellungen und KI-Zugriffsoptionen. Das Deaktivieren der automatischen Besuche belässt den privaten Bewegungsprotokoll verfügbar, ohne neue Atlas-Einträge zu erstellen.

Ältere Protokolle können vereinfachte zeitgesteuerte Routen und Statistiken enthalten, während einige ursprüngliche Daten entfernt werden. Sie können ein vollständiges ZIP-Backup des Bewegungsprotokolls exportieren, Routen als GPX oder eine Zeitleiste als CSV exportieren, einen Zeitraum löschen oder den gespeicherten Bewegungsprotokoll entfernen. Exportierungen, die nur Orte enthalten, lassen Bewegungsprotokolle und private Namen aus. Das Löschen des Bewegungsprotokolls belässt bestehende Atlas-Einträge; Ihre eigenen exportierten Backups bleiben unter Ihrer Kontrolle.

## Beschreiben Sie mit Apple Intelligence.

Ab Mapsake 1.15 können Sie Änderungen in der Funktion „Record“ auf kompatiblen Geräten und in unterstützten Sprachen beschreiben. Apples On-Device-Foundation-Modelle interpretieren Ihren Text, die aktuelle Liste, das Datum, die App-Sprache und alle Antworten auf Klarstellungsfragen. Mapsake ermittelt Ortsnamen aus den enthaltenen Daten und zeigt eine Vorschau an, bevor Sie die Änderung bestätigen. Ihr gespeichertes Atlas und Ihre Fotobibliothek werden nicht an das Modell gesendet.

Die Spracheingabe beginnt, wenn Sie das Mikrofon auswählen. Mapsake benötigt eine Spracherkennung auf dem Gerät, speichert keine Aufnahmen und lädt keine Audiodaten hoch. Es beendet eine Anfrage nach einer Pause und kann erneut zuhören, wenn Ihre Sprachanfrage eine Klarstellung benötigt. Das Schließen des Bildschirms, das Abbrechen oder das Verlassen der App stoppt die Aufnahme. Sie können stattdessen tippen. Diese Funktion ermöglicht keinen Remote-KI-Zugriff und stellt keine Verbindung zu einem Drittanbieter-KI-Dienst her.

## Fernzugriff auf KI

Der Remote-KI-Zugriff ist standardmäßig deaktiviert. Bevor er aktiviert werden kann, erklärt Mapsake den Datenfluss und fordert eine ausdrückliche Genehmigung an. Sie müssen dann einen einmaligen Pairing-Code erstellen und diesen verwenden, um ChatGPT, Claude oder einen anderen kompatiblen Model Context Protocol-Client zu verbinden.

Während die Funktion aktiviert ist, erstellt Mapsake ein temporäres Lesemodell, das die von Ihnen ausgewählten Reisekategorien enthält. Dieses Modell wird auf Ihrem Gerät verschlüsselt und die verschlüsselten Daten werden in Ihrer iCloud-CloudKit-Datenbank für bis zu 45 Tage gespeichert, wobei ältere Versionen durch neue ersetzt werden, wenn sich der Datensatz ändert. Metadaten, verschlüsselte Anfragen, Ergebnisse und Verbindungsberechtigungen werden nur so lange gespeichert, wie sie für den Betrieb der Verbindung erforderlich sind, laufen bei Bedarf ab und werden gelöscht oder ungültig gemacht, wenn Sie den Zugriff deaktivieren oder Assistenten trennen.

Bei einer authentifizierten Anfrage entschlüsselt der Mapsake-Server die ausgewählten Daten nur so lange im Arbeitsspeicher, wie es zur Bearbeitung dieser Anfrage erforderlich ist, und sendet dann die angeforderte Antwort an den von Ihnen verbundenen Drittanbieter-KI-Dienst. Mapsake speichert keine separate, unverschlüsselte Datenbank Ihrer Reisehistorie. Sobald eine Antwort an Ihren ausgewählten Anbieter gelangt, verarbeitet dieser sie gemäß seinen eigenen Datenschutzbestimmungen. Daten von Reisepässen (Chipdaten, Passbilder), Originalfotos und Rohdaten von Fotos werden niemals übertragen. Notizen, Fotostandzahlen und -daten, Passstempel, Bearbeitungen, Importe und Exporte haben jeweils separate Einstellungen.

Die Weiterleitung erfordert nach Herkunft gefilterte Daten von einer kompatiblen Version von Mapsake; ältere Versionen können keine Daten für Remote AI Access bereitstellen. Datensätze, die von Google stammen, Datensätze, die Google-Daten mit anderen Quellen kombinieren, und Datensätze, deren Herkunft nicht überprüft werden kann, werden von KI-Antworten, -Gesamtergebnissen, -Bearbeitungen, -Importen und -Exporten ausgeschlossen. Nur zulässige Datensätze tragen zu den KI-Gesamtergebnissen bei, die daher kleiner sein können als die Gesamtergebnisse in Ihrer App.

Remote-Änderungen werden zurück zu Mapsake übermittelt und mit dem aktuellen autoritativen Datensatz abgeglichen. Sensible Änderungen erfordern eine exakte, aktuelle Bestätigung, Importe zeigen eine native Vorschau, bevor sie gespeichert werden, manuelle Konflikte werden beibehalten, und der PIN-Schutz beim Export gilt weiterhin. Sie können einzelne Berechtigungen deaktivieren, einen Client trennen, alle Clients trennen oder den Remote-KI-Zugriff in den Einstellungen deaktivieren.

## Optionale Netzwerkdienste

Mapsake kann optionale Informationen von Wikipedia, OEC und Open-Meteo abrufen, nachdem Sie diese Funktionen aktiviert haben. Diese Anfragen enthalten das Land, die Stadt, die Koordinaten oder andere Orte, die benötigt werden, um den angeforderten Artikel, die Wirtschaftsdaten oder das Wetter abzurufen, senden jedoch nicht Ihre gesamte Atlas- oder Fotobibliothek. Jeder Anbieter verarbeitet normale Netzwerkdaten gemäß seinen eigenen Bedingungen.

Die optionale Frankfurter-Verbindung lädt eine öffentliche Wechselkurstabelle nur herunter, wenn Sie diese aktualisieren. Ihr Betrag, die ausgewählten Währungen und Ihre Reisedaten werden nicht übertragen. Sie können diese Verbindung in den Einstellungen deaktivieren und weiterhin zuvor heruntergeladene Kurse offline verwenden. Frankfurter empfängt normale Netzwerkinformationen, wie z. B. Ihre IP-Adresse.

Wenn Sie einen selbst gehosteten Immich-Server oder einen unterstützten Importdienst verbinden, kontaktiert Mapsake den von Ihnen ausgewählten Dienst nur für die Funktion, die Sie anfordern. Zugriffstoken und Server-Anmeldeinformationen werden in einer plattformgeschützten Speicherung gespeichert, sofern unterstützt. Importierte Daten werden vor der Zusammenführung in den autoritativen Mapsake-Datensatz angezeigt und zusammengeführt; der verbundene Anbieter bleibt für seine eigenen Dienste und Datenschutzpraktiken verantwortlich.

Verwenden Sie für Immich möglichst HTTPS. Wenn Sie ausdrücklich HTTP mit einer privaten IP-Adresse im lokalen Netzwerk, einer Loopback-Adresse oder einem `.local`-Namen verwenden, der zu einer solchen Adresse aufgelöst wird, werden Ihr API-Schlüssel, Aufnahmeorte, Aufnahmedaten und Vorschaubilder unverschlüsselt übertragen. Verwenden Sie HTTP nur in einem vertrauenswürdigen Netzwerk. Mapsake wechselt nie von HTTPS zu HTTP und folgt keinen Weiterleitungen von Immich-Servern, die HTTP verwenden.

## Google Kalender und ausgewählte Google Drive-Fotos

Wenn du Google Kalender verbindest, liest Mapsake deine Kalenderliste, damit du Kalender auswählen kannst. Aus diesen Kalendern liest die App bevorstehende Termine einschließlich Titel, Ort, Datum, Status und deiner eigenen Teilnahmeantwort, um Reiseziele für deine Pläne vorzuschlagen. Sie erstellt, bearbeitet oder löscht niemals Google-Termine.

Wenn du Google Drive verbindest, beschränkt Googles Dateiauswahl den Zugriff auf die von dir ausgewählten Fotos. Mapsake liest Metadaten zu Standort, Aufnahmezeit, Kamera und Höhe, ohne Bilder herunterzuladen oder dein gesamtes Drive aufzulisten. Obwohl Googles Berechtigung für ausgewählte Dateien Änderungen daran erlaubt, verwendet Mapsake sie ausschließlich zum Lesen von Metadaten.

Die Verarbeitung erfolgt auf Ihrem Gerät. Ereignistitel und Ereignisstandorttexte sind temporär; sie werden nicht in Synchronisationsprotokollen gespeichert oder an Entwicklerserver gesendet. Token bleiben nur auf dem Gerät im Schlüsselbund gespeichert. Importierte Orte, Daten, Fotoanzahlen und gehashte Kalenderprotokolle können in Ihrem Reiseverlauf gespeichert und über Ihre private iCloud-Datenbank synchronisiert werden. Freigaben und lokale Exporte unterliegen ihren eigenen Einstellungen. Google-Daten werden von Remote AI Access ausgeschlossen, wie oben beschrieben.

### Wer Google-Daten erhält

Apple verarbeitet importierte Orte, Daten, Fotoanzahlen und Synchronisierungsprotokolle für die private iCloud-Synchronisierung. Wenn Sie Freunde, öffentliche Links oder Exporte wählen, erhalten die ausgewählten Empfänger die Reisedatenfelder, die Sie für diese Funktion freigeben. Optionale Netzwerkdienste erhalten nur die oben beschriebenen Ortsanfragen. Wenn Sie Feedback senden, erhält der Mapsake-Support Ihre Nachricht und die von Ihnen aktivierten Anhänge oder Diagnosekategorien. Mapsake verkauft keine Google-Nutzerdaten und gibt sie nicht an Werbetreibende oder Datenhändler weiter.

### Wie Google-Daten geschützt werden

Google-API- und Tokenanfragen verwenden HTTPS, um Daten während der Übertragung zu verschlüsseln. Google-Zugangsdaten werden im gerätegebundenen Schlüsselbund von Apple ohne iCloud-Schlüsselbundsynchronisierung gespeichert. Kalenderanfragen verwenden eine flüchtige Netzwerksitzung ohne dauerhaften URL- oder Cookie-Cache. Importierte Reisedatensätze und der Drive-Metadaten-Cache nutzen den lokalen App-Speicher. Der Metadaten-Cache ist zum Ausschluss aus Gerätesicherungen markiert. Die private iCloud-Synchronisierung verwendet Apples CloudKit-Zugriffskontrollen. Kopien, die Sie exportieren oder teilen, bleiben unter der Kontrolle ihrer Empfänger.

### Aufbewahrung und Löschung von Google-Daten

Für ausgewählte Drive-Fotos mit nutzbaren Standortdaten speichert Mapsake außerdem einen lokalen Metadaten-Cache, der die Drive-Datei-ID, die geografische Breite, die geografische Länge sowie die verfügbare Aufnahmezeit, die Kameramarke und das Kameramodell sowie die Höhe enthält. Dieser Cache ermöglicht es Mapsake, Orte wiederherzustellen und Fotofilter anzuwenden, ohne die ausgewählten Dateien erneut lesen zu müssen. Er bleibt über mehrere App-Starts hinweg erhalten, ohne dass eine automatische Ablaufzeit besteht. Der Roh-Cache wird nicht mit iCloud synchronisiert, und Mapsake kennzeichnet die Cache-Datei als von Geräte-Backups ausgeschlossen.

Das Abmelden von Google entfernt die gespeicherten Anmeldeinformationen von Mapsake auf diesem Gerät und verhindert zukünftigen Zugriff über diese Verbindung. Es löscht keine zwischengespeicherten Metadaten, importierten Reiseverlauf oder Synchronisationsprotokolle. Sie können den Zugriff von Mapsake auch in Ihrem Google-Konto widerrufen.

Um den lokalen Foto-Metadaten-Cache zu löschen, einschließlich der Drive-Einträge, öffnen Sie Einstellungen, Erweitert, Bilddatenbank und wählen Sie dann "Neuindizierung erzwingen". Dadurch wird der gesamte Fotoindex gelöscht, und Ihre markierten Orte bleiben erhalten. Ein späterer Import kann den Index wiederherstellen. Das Löschen aller Daten in "Daten verwalten" löscht auch diesen lokalen Cache und entfernt importierte Reiseverläufe. Sie können stattdessen einzelne importierte Orte löschen. Diese Aktionen löschen weder Ihre ursprünglichen Google-Dateien noch Ereignisse, Caches auf anderen Geräten oder Kopien, die Sie exportiert oder freigegeben haben.

Kalendersynchronisationsprotokolle und, in kompatiblen Versionen zur Verfolgung von Datenquellen, KI-Herkunftsprotokolle werden zusammen mit Ihrer privaten, synchronisierten Konfiguration gespeichert, ohne dass eine automatische Ablaufzeit besteht. Kalenderprotokolle enthalten gehashte Kennungen der Datenquelle sowie Schnappschüsse von importierten Orten und Daten, um Importentscheidungen zu speichern. KI-Herkunftsprotokolle verwenden Datensatzkennungen, Orts-Hashes und Fingerabdrücke, um zu verhindern, dass Google-Daten KI-Clients erreichen. Sie enthalten keine Originalfotos, rohe Drive-Metadaten oder Ereignistitel oder Standorttexte. Diese Protokolle können auch nach dem Abmelden, dem Löschen von Orten oder der Auswahl von "Alle Daten löschen" erhalten bleiben. Verwenden Sie die App-Datenlöschfunktionen von Apple in den iCloud-Einstellungen, um verbleibende private iCloud-Daten zu entfernen, und löschen Sie die entsprechenden Daten auf Ihren anderen Geräten. Bestehende Backups, Exporte und Kopien bei Empfängern bleiben unter der Kontrolle ihrer jeweiligen Eigentümer.

Mapsakes Nutzung und Weitergabe von Informationen aus Google APIs entspricht der Google API Services User Data Policy einschließlich ihrer Anforderungen zur eingeschränkten Nutzung. Mapsake verwendet Google-Daten weder für Werbung noch zum Trainieren allgemeiner KI-Modelle.

[Nutzerdatenrichtlinie für Google API-Dienste](https://developers.google.com/terms/api-services-user-data-policy)

## Optionaler Import von Yandex Disk.

Wenn Sie Yandex Disk verbinden, verwaltet Yandex die Anmeldung und gewährt Mapsake Zugriff auf Ihr gesamtes Disk-Konto. Mapsake durchsucht nur den von Ihnen ausgewählten Ordner und dessen Unterordner. Es liest GPS-Daten und Aufnahmezeitpunkt-Metadaten von Fotos und lädt bei fehlendem GPS vorübergehend ausgewählte Originaldateien herunter, um EXIF-Daten auf Ihrem Gerät zu lesen. Downloads sind begrenzt und werden einzeln verarbeitet. Die temporären Originaldateien werden nach dem Lesen gelöscht; keine Fotos oder Tokens werden an die Server der Mapsake-Entwickler gesendet.

Die Anmeldedaten werden im gerätegebundenen Schlüsselbund gespeichert. Kontoinformationen und Ressourcenidentifikatoren, abgeleitete Koordinaten, Daten und der Fortschritt des Scans können lokal gespeichert werden, um einen unterbrochenen Import fortzusetzen. Unbekannte Aufnahmezeitpunkte bleiben unbekannt. Sie überprüfen die resultierenden Orte, bevor Sie diese in Ihr Atlas integrieren, wobei Ihre bestehenden privaten iCloud-Einstellungen und optionalen Freigabeeinstellungen berücksichtigt werden. Dieser Import fügt Orte hinzu, nicht Fotos, zu Photo Explorer. Das Trennen bewahrt die importierten Orte und manuellen Änderungen. Sie können den Zugriff in Ihrem Yandex-Konto widerrufen und die Verbindung wiederherstellen, wenn die Autorisierung abläuft. Yandex verarbeitet Netzwerk-Anfragen und den Zugriff auf das Konto gemäß seinen eigenen Datenschutzbestimmungen.

## Freunde und öffentliche Freigabe

Freunde und die Synchronisierung zwischen Geräten verwenden Apple CloudKit. Öffentliche Karten und Maplight-Seiten sind optionale Funktionen, die nur die angezeigten Informationen wie Ansichten, Statistiken, ungefähre Bereiche oder andere Felder freigeben. Originalfotos werden niemals übertragen. Öffentliche Links können widerrufen und können so konfiguriert werden, dass sie ablaufen.

## Rückmeldung innerhalb der App

Wenn Sie uns gezielt Feedback über Mapsake senden, empfängt unser Support-Team die Kategorie, die Nachricht, eine optionale Kontaktadresse, den App- und Gerätekontext sowie nur die Anhänge oder Diagnosekategorien, die im Formular als aktiviert angezeigt werden. Zu den Diagnoseoptionen können Protokolle, Leistungs- oder Temperaturdaten, der iCloud-Status, Details zur Ländereinstellung, der Status Ihrer Freunde oder andere Materialien gehören, die zur Reproduktion des Problems erforderlich sind. Feedback-Uploads können nach einer Unterbrechung fortgesetzt werden. Wir verwenden diese Informationen ausschließlich für Support, Sicherheit, Zuverlässigkeit und Produktverbesserungen, speichern sie nur so lange, wie es für diese Zwecke vernünftig erforderlich ist, und fügen sie nicht zu einer Marketingliste hinzu.

Du kannst ausführliche Movement-Daten separat an Feedback anhängen. Dabei erhält der Entwickler genaue Standorte und Zeitstempel für den gewählten Zeitraum sowie Gerätequellen, geschätzte Verkehrsmittel, Genauigkeit, gespeicherte Korrekturen, Einstellungen und private Ortsnamen. Diese Option ist standardmäßig ausgeschaltet, berücksichtigt bestehende Löschungen und fragt vor dem Senden nach einer Bestätigung. Fotos und Zugangsdaten werden nicht mitgesendet.

## Maplight

Maplight wandelt Fotostandorte in ungefähre beleuchtete Ursprünge um. Bevor die Maplight-Historie gespeichert oder synchronisiert wird, werden die Koordinaten auf eine ungefähre Geohash-Zelle von 1 km reduziert. Ihre privaten iCloud-Datensätze enthalten nur diese ungefähre Zelle, die zugehörigen Quellkategorien und das früheste Erfassungsdatum. Sie enthalten niemals Fotopixel oder Rohfotokoordinaten.

Das Entfernen eines Quellfotos löscht keine Maplight-Entdeckung. Du kannst Maplight explizit aus den derzeit verfügbaren Quellen neu erstellen oder den Verlauf löschen. Das Teilen mit Freunden ist standardmäßig deaktiviert und sendet nur Gesamtergebnisse, niemals einzelne Zellen, Datumsangaben, Quellen oder einen digitalen Fußabdruck.

Die öffentliche Maplight-Ansicht ist eine separate, optional aktivierbare Funktion. Wenn sie aktiviert ist, werden Statistiken und allgemeinere Zellen ohne Datumsangaben, Quellen, genauen Ursprüngen, Fotos oder der privaten Maplight-Erfolgsgeschichte veröffentlicht. Die öffentliche Seite kennzeichnet das Ergebnis als verallgemeinert, um die Privatsphäre zu schützen.

## Diese Website

Diese Website verwendet **Google Analytics** um Seitenbesuche, Referral- und Kampagnenquellen, allgemeine Geräte- und Browserinformationen, ungefähre Geografie und Aktionen wie das Öffnen eines App Store-Links zu verstehen. Google kann Identifikatoren, Cookies und IP-Adressinformationen gemäß seinen eigenen Bedingungen verarbeiten. Wir verwenden diese Informationen, um die Website zu bewerten und zu verbessern, und kombinieren sie nicht mit einem Mapsake-Reiseatlas.

Sie können Cookies in Ihrem Browser einschränken, einen Inhaltsblocker verwenden oder die Google-Browser-Erweiterung verwenden, um sich von Google Analytics abzumelden. Standardmäßige Serverprotokolle können auch kurzzeitig Anfragen wie IP-Adresse und Zeitstempel für Sicherheits- und Zuverlässigkeitszwecke protokollieren.

Der kostenlose Photo Map Maker und Photo Location Finder lesen ausgewählte Metadaten von Bildern in Ihrem Browser. Fotodateien, Dateinamen, Koordinaten, Daten, Kameradetails, ausgewählte Karten, Flugpläne und Radiuskoordinaten werden nicht an Google Analytics gesendet. Ausgewählte Karten werden im lokalen Speicher dieses Browsers gespeichert, bis Sie sie löschen.

## Website-Feedback

Nur Text. [Feedback-Formular für die Website](https://mapsake.app/de/feedback) speichert die Kategorie, die Nachricht, eine optionale Kontaktadresse, den Zeitpunkt der Übermittlung und ein Quelllabel mit dem Wert Website. Es werden keine Dateien akzeptiert oder App-Protokolle, Fotodaten, Maplight-Daten oder andere In-App-Diagnosedaten erfasst. Das Feedback wird verwendet, um Support-Anfragen zu beantworten, Probleme zu reproduzieren und Mapsake zu verbessern. Es wird nicht zu einer Marketingliste hinzugefügt.

Das Formular verwendet **Cloudflare Turnstile** um automatisierte Spam-Nachrichten zu verhindern. Cloudflare verarbeitet Browser- und Netzwerkinformationen, die zur Bewertung der Herausforderung gemäß seinen Datenschutzbestimmungen erforderlich sind. Mapsake überprüft die kurzlebige Antwort und verwendet vorübergehend eine IP-Adresse zur Ratenbegrenzung, speichert diese Adresse jedoch nicht mit dem Feedback-Datensatz.

## Karten-Suche und -Kacheln.

Der Map Radius Calculator sendet Standorttexte nur dann an Mapsake, wenn Sie auf die Schaltfläche Suchen klicken. Der Server leitet diesen Text an den Nominatim-Dienst der OpenStreetMap Foundation weiter, ohne Ihre IP-Adresse weiterzuleiten, speichert die zurückgegebenen Ortsinformationen für maximal sieben Tage und schließt die Abfrage nicht in die Mapsake-Analysen ein. Sie können auf Karten klicken oder Koordinaten verwenden, ohne eine Ortsuche durchzuführen.

Die Radius-Karte lädt Kartenstile und Kacheln von OpenFreeMap. Wie bei jedem Remote-Kachel-Dienst empfängt der Anbieter gewöhnliche Netzwerk-Anfrageinformationen wie IP-Adresse, User-Agent und die angeforderten Kachelbereiche. Die anderen Browser-Tools verwenden geografische Daten, die mit dieser Website gebündelt sind, und benötigen keinen aktiven Kachel-Dienst.

## Was wir nicht tun.

- Keine Werbung. Keine Werbenetzwerke. Keine Werbeverfolgung.
- Ihre Daten werden weder verkauft noch vermietet – niemals.
- Für die Nutzung der Kern-App ist kein Konto erforderlich.
- Keine Verhaltensanalyse Ihrer Reise-Daten innerhalb der App.
- Es gibt keine versteckte Weitergabe an Drittanbieter-KI-Dienste.

## Ihre Kontrolle.

Sie können Mapsake-Daten innerhalb der App exportieren, sichern, wiederherstellen und dauerhaft löschen. Sie können öffentliche Links widerrufen, Freunde trennen, Netzwerk-Erweiterungen deaktivieren und den Zugriff auf Remote AI widerrufen. Das Löschen der App entfernt ihre lokalen Daten von diesem Gerät; private iCloud-Datensätze und -Backups unterliegen weiterhin Ihren iCloud-Einstellungen und den Aufbewahrungsrichtlinien von Apple. Um die Löschung von Feedback oder anderen Daten zu beantragen, die von den Mapsake-Supportsystemen gespeichert werden, kontaktieren Sie uns unter der unten angegebenen Adresse.

Wenn Mapsake einen Dienstleister im eigenen Namen einsetzt, ist dieser auf den angegebenen Zweck beschränkt und muss die Daten in Übereinstimmung mit dieser Richtlinie und den geltenden Anforderungen schützen. Dienste, die Sie unabhängig auswählen, einschließlich eines Drittanbieter-KI-Assistenten oder eines selbst gehosteten Servers, unterliegen ebenfalls ihren eigenen Bedingungen. Mapsake erlaubt es einem verbundenen Dienst niemals, Ihre Reiseinformationen für Werbung oder andere Profilerstellungen zu verwenden.

## Kinder

Die App richtet sich nicht an Kinder unter 13 und sammelt keine personenbezogenen Daten von ihnen.

## Änderungen

Wenn diese Richtlinie geändert wird, aktualisieren wir das Datum oben und veröffentlichen die neue Version hier. Wesentliche Änderungen werden, wo angemessen, in der App angezeigt.

## Browserbasierte, gemeinsam genutzte Karten.

Der Reisekarten-Ersteller speichert Entwürfe in Ihrem Browser. Durch das Teilen wird der ausgewählte Ortsname, der Standort, der Listenstatus, der Kartentitel, das Thema und die Projektion als öffentlicher Schnappschuss veröffentlicht. Jeder, der den Kurzlink hat, kann ihn anzeigen oder ihn zur Importierung in Mapsake überprüfen. Der Browser, der den Link erstellt, speichert seinen Veröffentlichungs-Schlüssel lokal. Das Abbestellen deaktiviert den Link und seinen Import-QR-Code; zuvor gespeicherte Bilder oder importierte Kopien bleiben bei ihren Empfängern. Ortsauswahlen, Titel und Abbestellungs-Schlüssel werden nicht an die Analyse gesendet.

## Kontakt.

[Support-Seite](https://mapsake.app/de/support)
