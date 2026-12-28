# Informativa sulla privacy

<p align="center">
  <a href="../../PRIVACY.md">English</a> ·
  <a href="../bg/PRIVACY.md">Български</a> ·
  <a href="../de/PRIVACY.md">Deutsch</a> ·
  <a href="../es/PRIVACY.md">Español</a> ·
  <a href="../fi/PRIVACY.md">Suomi</a> ·
  <a href="../fr/PRIVACY.md">Français</a> ·
  <strong>Italiano</strong> ·
  <a href="../ja/PRIVACY.md">日本語</a> ·
  <a href="../ko/PRIVACY.md">한국어</a> ·
  <a href="../pt/PRIVACY.md">Português (Brasil)</a> ·
  <a href="../ru/PRIVACY.md">Русский</a> ·
  <a href="../uk/PRIVACY.md">Українська</a> ·
  <a href="../zh-Hans/PRIVACY.md">简体中文</a>
</p>

<p align="center">
  <a href="README.md">Mapsake</a> · <a href="CONTRIBUTING.md">Contribuire</a> · <a href="SECURITY.md">Sicurezza</a>
</p>

**La vostra cronologia dei viaggi vi appartiene.**

Ultimo aggiornamento: 28 dicembre 2026 · [mapsake.app/privacy](https://mapsake.app/it/privacy)

**La versione più breve:** Mapsake è un'app orientata alla privacy che funziona localmente. Il tuo record di viaggio autoritativo viene archiviato sul tuo dispositivo e, quando disponibile, nel tuo database iCloud privato. Le funzionalità facoltative di condivisione, feedback, arricchimento, importazione e accesso remoto all'IA sono disabilitate o avviate dall'utente e sono descritte di seguito. L'app non contiene alcun SDK pubblicitario, non richiede un account Mapsake e non vende i tuoi dati.

## Cosa memorizza l'app e dove.

Tutto ciò che crei nell'app: i luoghi che segni come **visitato**, **luoghi in cui ho vissuto**, oppure **prossima destinazione**,, insieme a date, note, viaggi, impostazioni e dati importati, viene archiviato localmente sul tuo dispositivo. Quando iCloud è disponibile, Mapsake sincronizza anche i record supportati tramite il tuo database privato di CloudKit, in modo che i tuoi dispositivi Apple possano convergere sullo stesso record. Apple elabora tali dati in base ai termini di Apple.

Mapsake non mantiene un database di sviluppatori in testo non crittografato contenente la cronologia dei viaggi di ogni utente. Le credenziali del dispositivo e le preferenze di sicurezza vengono archiviate utilizzando lo storage della piattaforma Apple, come Keychain e UserDefaults. Il tuo dispositivo e iCloud sono le fonti autoritarie, a meno che tu non utilizzi deliberatamente una delle funzionalità di condivisione o servizio facoltative descritte di seguito.

## Foto e posizione.

Se scegli di importare luoghi dalla tua libreria foto, l'app legge le informazioni sulla posizione memorizzate con le tue foto per determinare dove sono state scattate. Questo avviene **sul tuo dispositivo**. Non riceviamo mai le tue foto o le loro posizioni. La conversione di queste posizioni in nomi di luoghi può utilizzare i servizi di Apple, secondo i termini di privacy di Apple.

## Cronologia dei movimenti opzionale

A partire da Mapsake 1.15, puoi abilitare i movimenti separatamente sul tuo iPhone o Apple Watch. Con il tuo permesso di localizzazione, registra osservazioni di posizione precise, percorsi, soste, timestamp, accuratezza e informazioni sul movimento o sui passi supportati, anche quando l'app è in background. La registrazione è disattivata fino a quando non la abiliti. Puoi metterla in pausa e controllare la qualità della registrazione e la conservazione dello spazio di archiviazione.

La cronologia dei movimenti e i nomi dei luoghi privati sono memorizzati sul tuo dispositivo e sincronizzati tramite il tuo database iCloud privato esistente, se disponibile. Le registrazioni vengono trasferite all'iPhone accoppiato e rimangono sull'Apple Watch fino a quando il telefono conferma un salvataggio permanente. Mapsake invia questi percorsi o nomi privati ai server dello sviluppatore solo se alleghi esplicitamente dati dettagliati di Movement al feedback. Restano esclusi da Amici, mappe pubbliche, widget e accesso all'IA remota. Maps utilizza i servizi Apple secondo i termini di Apple; il movimento risolve le etichette delle città a partire dai dati geografici inclusi.

Se si scegli visite automatiche dell'Atlas, le tappe significative possono aggiungere o estendere automaticamente i record di luoghi creati. Questi record dell'Atlas seguono le tue impostazioni di condivisione e di accesso all'IA esistenti. Disattivare le visite automatiche mantiene disponibile la cronologia dei movimenti privati senza creare nuovi record dell'Atlas.

La cronologia più vecchia può conservare percorsi e statistiche semplificati nel tempo, rimuovendo alcuni esempi originali. Puoi esportare un backup ZIP completo della cronologia dei movimenti, esportare percorsi come GPX o una sequenza temporale come CSV, eliminare un periodo o rimuovere la cronologia dei movimenti salvata. Le esportazioni che includono solo i luoghi omettono i percorsi dei movimenti e i nomi privati. L'eliminazione della cronologia dei movimenti conserva i record dell'Atlas esistenti; i tuoi backup esportati rimangono sotto il tuo controllo.

## Descrivi con Apple Intelligence.

A partire da Mapsake 1.15, puoi descrivere le modifiche nella funzione "Record" su dispositivi compatibili e nelle lingue supportate. I modelli Foundation di Apple, eseguiti sul dispositivo, interpretano il tuo testo, l'elenco corrente, la data, la lingua dell'app e qualsiasi risposta a domande di chiarimento. Mapsake risolve i nomi dei luoghi a partire dai dati integrati e mostra un'anteprima prima che tu approvi una modifica. La tua mappa salvata e la tua libreria fotografica non vengono inviate al modello.

L'input vocale inizia quando selezioni il microfono. Mapsake richiede il riconoscimento vocale sul dispositivo, non salva le registrazioni e non carica l'audio. Termina una richiesta dopo una pausa e potrebbe riascoltare se la tua richiesta vocale richiede chiarimenti. La chiusura dello schermo, l'annullamento o l'uscita dall'app interrompe l'ascolto. Puoi digitare invece. Questa funzionalità non abilita l'accesso all'IA remota né si connette a un provider di IA di terze parti.

## Accesso remoto all'IA

L'accesso remoto all'IA è disabilitato per impostazione predefinita. Prima che possa essere abilitato, Mapsake spiega il flusso di dati e richiede un'autorizzazione esplicita. Devi quindi creare un codice di accoppiamento univoco e utilizzarlo per connettere ChatGPT, Claude o un client compatibile con il protocollo di contesto del modello.

Mentre è abilitata, Mapsake crea un modello di lettura temporaneo che contiene le categorie di viaggio che hai selezionato. Questo modello viene crittografato sul tuo dispositivo e i frammenti crittografati vengono archiviati nel tuo database iCloud CloudKit pubblico per un massimo di 45 giorni, sostituendo le versioni precedenti quando il record cambia. I metadati, le richieste crittografate, i risultati e le autorizzazioni di connessione vengono conservati solo per il tempo necessario per operare la connessione, scadono quando è pratico e vengono eliminati o invalidati quando disattivi l'accesso o disconnetti gli assistenti.

Per una richiesta autenticata, il servizio di relay di Mapsake decrittografa i dati selezionati nella memoria del server solo per il tempo necessario per elaborare tale richiesta, quindi invia la risposta richiesta al provider di intelligenza artificiale di terze parti a cui sei connesso. Mapsake non mantiene un database separato della cronologia dei tuoi viaggi in testo non crittografato. Una volta che una risposta raggiunge il provider scelto, tale provider la elabora in base alle proprie condizioni di privacy. I dati del chip del passaporto, le immagini del passaporto, le foto originali e i metadati delle foto non sono mai inclusi. Note, conteggi di foto e date, timbri del passaporto, modifiche, importazioni ed esportazioni hanno ciascuno controlli separati.

Il relay richiede dati filtrati per sorgente da una versione compatibile di Mapsake; le versioni precedenti non possono fornire dati di accesso all'IA remota. I record derivati da Google, i record che combinano dati di Google con altre fonti e i record la cui origine non può essere verificata sono esclusi dalle risposte, dai totali, dalle modifiche, dalle importazioni e dalle esportazioni dell'IA. Solo i record idonei contribuiscono ai totali dell'IA, che possono quindi essere inferiori ai totali nella tua app.

Le scritture remote vengono accodate e reindirizzate a Mapsake e verificate rispetto al record autoritativo corrente. Le modifiche sensibili richiedono una conferma esatta e aggiornata, le importazioni mostrano un'anteprima nativa prima del salvataggio, i conflitti manuali vengono preservati e la protezione PIN dell'esportazione è ancora in vigore. Puoi disabilitare le autorizzazioni individuali, disconnettere un client, disconnettere tutti i client o disabilitare l'accesso remoto all'IA nelle impostazioni.

## Servizi di rete facoltativi

Mapsake può richiedere informazioni opzionali di Wikipedia, OEC e Open-Meteo dopo aver abilitato tali funzionalità. Queste richieste contengono il paese, la città, le coordinate o qualsiasi altro luogo necessario per restituire l'articolo, i dati economici o le informazioni meteorologiche richiesti, ma non inviano l'intera mappa o libreria di foto. Ogni provider elabora le normali informazioni di rete in base ai propri termini.

La connessione opzionale di Frankfurter scarica una tabella pubblica dei tassi di cambio solo quando si aggiorna. L'importo, le valute selezionate e i dati di viaggio non vengono inviati. È possibile disabilitare questa connessione nelle impostazioni e continuare a utilizzare i tassi di cambio scaricati in precedenza offline. Frankfurter riceve informazioni di rete ordinarie, come il tuo indirizzo IP.

Se connetti un server Immich auto-ospitato o un provider di importazione supportato, Mapsake contatta il servizio che hai selezionato solo per la funzionalità che richiedi. I token di accesso e le credenziali del server vengono archiviati nello storage protetto dalla piattaforma, ove supportato. I dati importati vengono visualizzati in anteprima e uniti al record Mapsake autoritativo; il provider connesso rimane responsabile dei propri servizi e delle proprie pratiche sulla privacy.

Usa HTTPS per Immich quando possibile. Se scegli esplicitamente HTTP per un indirizzo IP privato della rete locale, un indirizzo di loopback o un nome `.local` che si risolve in uno di questi indirizzi, la chiave API, i luoghi e le date degli scatti e le miniature delle foto vengono trasmessi senza crittografia. Usa HTTP solo su reti fidate. Mapsake non passa mai da HTTPS a HTTP e non segue i reindirizzamenti da un server Immich che usa HTTP.

## Google Calendar e foto selezionate da Google Drive

Se colleghi Google Calendar, Mapsake legge l’elenco dei calendari per permetterti di selezionarli. Legge gli eventi futuri di quei calendari, inclusi titoli, luoghi, date, stato e la tua risposta di partecipazione, per suggerire destinazioni per i tuoi programmi di viaggio. Non crea, modifica o elimina mai eventi Google.

Se colleghi Google Drive, il selettore di Google limita l’accesso alle foto che scegli. Mapsake legge metadati su posizione, ora dello scatto, fotocamera e altitudine, senza scaricare immagini né elencare l’intero Drive. Anche se l’autorizzazione di Google per i file selezionati consente di modificarli, Mapsake la usa solo per leggere i metadati.

L'elaborazione avviene sul tuo dispositivo. I titoli degli eventi e il testo della posizione dell'evento sono temporanei; non vengono memorizzati nelle ricevute di sincronizzazione né inviati ai server degli sviluppatori. I token rimangono solo nel Keychain del dispositivo. I luoghi, le date, i conteggi delle foto e le ricevute del calendario con hash possono essere memorizzati nel tuo record di viaggio e sincronizzati tramite il tuo database privato di iCloud. La condivisione e le esportazioni locali sono soggette alle proprie impostazioni. I dati derivati da Google sono esclusi dall'accesso all'IA remota, come descritto sopra.

### Chi riceve i dati di Google

Apple elabora i luoghi, le date, i conteggi delle foto e le registrazioni di sincronizzazione importati per la sincronizzazione privata con iCloud. Se scegli Amici, link pubblici o esportazioni, i destinatari selezionati ricevono i campi di viaggio che approvi per quella funzione. I servizi di rete facoltativi ricevono solo le ricerche dei luoghi descritte sopra. Se invii un feedback, il supporto Mapsake riceve il messaggio e gli allegati o le categorie diagnostiche che abiliti. Mapsake non vende i dati degli utenti Google e non li divulga a inserzionisti o intermediari di dati.

### Come vengono protetti i dati di Google

Le richieste alle API di Google e le richieste di token utilizzano HTTPS per crittografare i dati in transito. Le credenziali Google sono archiviate nel portachiavi Apple vincolato al dispositivo, senza sincronizzazione con il portachiavi iCloud. Le richieste di Calendario utilizzano una sessione di rete effimera senza cache persistente di URL o cookie. I dati di viaggio importati e la cache dei metadati di Drive utilizzano lo spazio di archiviazione locale dell’app. La cache dei metadati è contrassegnata per essere esclusa dai backup del dispositivo. La sincronizzazione privata con iCloud utilizza i controlli di accesso CloudKit di Apple. Le copie che scegli di esportare o condividere restano sotto il controllo dei destinatari.

### Conservazione ed eliminazione dei dati di Google

Per le foto di Drive selezionate con dati di posizione utilizzabili, Mapsake conserva anche una cache di metadati locale contenente l'ID del file di Drive, la latitudine, la longitudine e l'ora di acquisizione disponibile, la marca e il modello della fotocamera e l'altitudine. Questa cache consente a Mapsake di ricostruire i luoghi e applicare filtri fotografici senza dover leggere nuovamente i file selezionati. Rimane attiva anche dopo aver riavviato l'app, senza un periodo di scadenza automatico. La cache grezza non viene sincronizzata con iCloud e Mapsake contrassegna il file della cache come escluso dai backup del dispositivo.

L'uscita da Google rimuove le credenziali salvate di Mapsake su quel dispositivo e interrompe l'accesso futuro tramite tale connessione. Non elimina i metadati memorizzati nella cache, i record di viaggio importati o le ricevute di sincronizzazione. Puoi anche revocare l'accesso di Mapsake nel tuo account Google.

Per cancellare la cache locale dei metadati delle foto, inclusi gli elementi di Drive, apri Impostazioni, Avanzate, Database di immagini, quindi scegli Forza reindicizzazione. Questo cancella l'intero indice delle foto e lascia intatti i tuoi luoghi contrassegnati; un'importazione successiva può ricostruire l'indice. Eliminare tutti i dati in Gestisci dati cancella anche questa cache locale e rimuove i record di viaggio importati. Invece, puoi eliminare singoli luoghi importati. Queste azioni non eliminano i tuoi file Google originali o gli eventi, le cache su altri dispositivi o le copie che hai esportato o condiviso.

Le ricevute di sincronizzazione del calendario e, nelle versioni compatibili di tracciamento della sorgente, le ricevute di origine dell'IA vengono conservate con la tua configurazione privata e sincronizzata, senza un periodo di scadenza automatico. Le ricevute del calendario conservano gli identificatori di origine con hash e le istantanee dei luoghi e delle date importate per ricordare le decisioni di importazione. Le ricevute di origine dell'IA utilizzano gli identificatori di registro, gli hash di posizione e le impronte digitali per impedire che i dati di Google raggiungano i client dell'IA. Non contengono foto originali, metadati grezzi di Drive, né titoli di eventi o testo di posizione. Queste ricevute possono rimanere anche dopo aver effettuato la disconnessione, aver eliminato luoghi o aver scelto Elimina tutti i dati. Utilizza i controlli di eliminazione dei dati dell'app di Apple nelle impostazioni di iCloud per rimuovere i record privati di iCloud rimanenti ed elimina i dati corrispondenti sui tuoi altri dispositivi. I backup, le esportazioni e le copie dei destinatari già esistenti restano sotto il controllo dei rispettivi proprietari.

L’uso e il trasferimento da parte di Mapsake delle informazioni ricevute dalle API Google rispettano le Norme sui dati utente dei servizi API di Google, inclusi i requisiti di utilizzo limitato. Mapsake non usa i dati Google per pubblicità o per addestrare modelli di IA di uso generale.

[Norme sui dati utente dei servizi API di Google](https://developers.google.com/terms/api-services-user-data-policy)

## Importazione facoltativa da Yandex Disk.

Se connetti Yandex Disk, Yandex gestisce l'accesso e concede a Mapsake l'accesso in sola lettura all'intero account Disk. Mapsake esamina solo la cartella che selezioni e le sue sottocartelle. Legge i metadati GPS e la data di acquisizione delle foto e, in assenza di GPS, scarica temporaneamente i file originali selezionati per leggere i dati EXIF sul tuo dispositivo. I download sono limitati e vengono elaborati uno alla volta. I file originali temporanei vengono eliminati dopo la lettura; nessuna foto o token viene inviata ai server degli sviluppatori di Mapsake.

Le credenziali sono memorizzate nello spazio di archiviazione Keychain, legato al dispositivo. Informazioni sull'account e identificatori delle risorse, coordinate derivate, date e l'avanzamento dell'importazione possono essere conservati localmente per riprendere un'importazione interrotta. Le date di acquisizione sconosciute rimangono sconosciute. Esamini i luoghi risultanti prima di integrarli nella tua mappa, nel rispetto delle tue impostazioni iCloud private e delle opzioni di condivisione facoltative. Questa importazione aggiunge luoghi, non foto, a Photo Explorer. La disconnessione conserva i luoghi importati e le modifiche manuali. Puoi revocare l'accesso nel tuo account Yandex e riconnetterti quando l'autorizzazione scade. Yandex elabora le richieste di rete e l'accesso all'account in base ai propri termini di privacy.

## Amici e condivisione pubblica

Amici e sincronizzazione tra dispositivi utilizzano Apple CloudKit. Le mappe pubbliche e le pagine Maplight sono funzionalità facoltative che mostrano solo le viste, le statistiche, le aree approssimative o altri campi visualizzati nella schermata di condivisione. Le foto originali non sono mai incluse. I link pubblici possono essere revocati e possono essere configurati per scadere.

## Feedback all'interno dell'app

Quando invii intenzionalmente feedback a Mapsake, il nostro servizio di supporto riceve la categoria, il messaggio, un indirizzo di contatto facoltativo, il contesto dell'app e del dispositivo e solo gli allegati o le categorie di diagnostica visualizzate come abilitate nel modulo. Le opzioni di diagnostica possono includere log, dati di prestazioni o di temperatura, lo stato di iCloud, dettagli di configurazione regionale, lo stato dei tuoi amici o altri materiali necessari per riprodurre il problema. I caricamenti di feedback possono essere ripresi dopo un'interruzione. Utilizziamo queste informazioni solo per il supporto, la sicurezza, l'affidabilità e il miglioramento del prodotto, le conserviamo solo per il tempo ragionevolmente necessario a tali scopi e non le aggiungiamo a una lista di marketing.

Puoi scegliere separatamente di allegare dati dettagliati di Movement al feedback. Lo sviluppatore riceverà posizioni e orari esatti del periodo selezionato, dispositivi di origine, stime dei mezzi di trasporto, precisione, correzioni salvate, preferenze e nomi privati dei luoghi. L’opzione è disattivata per impostazione predefinita, rispetta le eliminazioni esistenti e chiede conferma prima dell’invio. Foto e credenziali sono escluse.

## Maplight

Maplight trasforma le posizioni delle foto in origini illuminate approssimative. Prima che la cronologia di Maplight venga memorizzata o sincronizzata, le coordinate vengono ridotte a una cella di geohash di circa 1 km. I suoi record iCloud privati contengono solo tale cella approssimativa, le categorie di origine corrispondenti e la data di acquisizione più antica. Non contengono pixel di foto o coordinate di foto grezze.

La rimozione di una foto di origine non elimina una scoperta di Maplight. Puoi ricostruire esplicitamente Maplight dalle fonti attualmente disponibili o cancellarne la cronologia. La condivisione con gli amici è disattivata per impostazione predefinita e invia solo totali, mai celle, date, fonti o un’impronta geografica.

La Maplight pubblica è una funzionalità opzionale separata. Quando è abilitata, pubblica statistiche e celle generalizzate senza date, fonti, origini esatte, foto o cronologia dei risultati privati di Maplight. La pagina pubblica etichetta il risultato come generalizzato per motivi di privacy.

## Questo sito web

Questo sito web utilizza **Google Analytics** per comprendere le visite alle pagine, le fonti di riferimento e di campagna, le informazioni generali sul dispositivo e sul browser, la geografia approssimativa e le azioni, come l'apertura di un collegamento App Store. Google può elaborare identificatori, cookie e informazioni sull'indirizzo IP in base ai propri termini. Utilizziamo queste informazioni per valutare e migliorare il sito web e non le combiniamo con un atlante di viaggi Mapsake.

È possibile limitare i cookie nel browser, utilizzare un blocco di contenuti o utilizzare l'estensione del browser di Google per disattivare Google Analytics. I registri del server standard possono anche registrare brevemente richieste come indirizzo IP e timestamp per motivi di sicurezza e affidabilità.

Il creatore di mappe fotografiche e il localizzatore di foto gratuiti leggono i metadati selezionati delle tue immagini nel tuo browser. I file fotografici, i nomi dei file, le coordinate, le date, i dettagli della fotocamera, le selezioni di mappa visitata, gli itinerari degli aeroporti e le coordinate del raggio non vengono inviati a Google Analytics. Le selezioni di mappa visitata vengono salvate nella memoria locale di questo browser fino a quando non le cancelli.

## Feedback del sito web

Solo testo. [modulo di feedback del sito web](https://mapsake.app/it/feedback) memorizza la categoria, il messaggio, l'indirizzo di contatto facoltativo, l'ora di invio e un'etichetta di origine con il valore Sito web. Non accetta file né raccoglie registri delle applicazioni, dati fotografici, dati Maplight o altre diagnostiche interne. I feedback vengono utilizzati per rispondere alle richieste di supporto, riprodurre problemi e migliorare Mapsake. Non vengono aggiunti a una lista di marketing.

Il modulo utilizza **Cloudflare Turnstile** per prevenire lo spam automatizzato. Cloudflare elabora le informazioni del browser e della rete necessarie per valutare la sfida in base ai propri termini di privacy. Mapsake verifica la risposta di breve durata e utilizza temporaneamente un indirizzo IP per la limitazione della velocità, ma non memorizza tale indirizzo con il feedback.

## Ricerca e tile della mappa.

Il calcolatore del raggio della mappa invia il testo della posizione solo a Mapsake quando si preme il pulsante Cerca. Il server inoltra questo testo al servizio Nominatim della OpenStreetMap Foundation senza inoltrare il tuo indirizzo IP, memorizza nella cache i risultati della posizione per un massimo di sette giorni e non include la query nelle analisi di Mapsake. È possibile utilizzare i clic sulla mappa o le coordinate senza eseguire una ricerca di posizione.

La mappa del raggio carica stili di mappa e tile da OpenFreeMap. Come per qualsiasi servizio di tile remoto, il provider riceve informazioni ordinarie dalla richiesta di rete, come l'indirizzo IP, l'user agent e le aree di tile richieste. Gli altri strumenti del browser utilizzano i dati geografici inclusi in questo sito web e non richiedono un provider di tile attivo.

## Cosa non facciamo.

- Nessuna pubblicità. Nessuna rete pubblicitaria. Nessun tracciamento pubblicitario.
- I tuoi dati non vengono mai venduti o ceduti in affitto.
- Non è richiesto un account per utilizzare l'app principale.
- Nessuna analisi comportamentale dei tuoi dati di viaggio all'interno dell'app.
- Nessuna condivisione nascosta con provider di intelligenza artificiale di terze parti.

## Il vostro controllo.

Puoi esportare, eseguire il backup, ripristinare ed eliminare permanentemente i dati di Mapsake dall'interno dell'app. Puoi revocare i collegamenti pubblici, disconnettere gli amici, disabilitare le funzionalità di arricchimento della rete e revocare l'accesso all'IA remota. La disinstallazione dell'app rimuove i suoi dati locali da quel dispositivo; i record iCloud privati e i backup rimangono soggetti alle tue impostazioni iCloud e alle politiche di conservazione di Apple. Per richiedere la cancellazione di feedback o di altri dati conservati dai sistemi di supporto di Mapsake, contattaci utilizzando l'indirizzo indicato di seguito.

Quando Mapsake utilizza un provider di servizi che agisce per suo conto, tale provider è limitato allo scopo divulgato e deve proteggere i dati in conformità con questa politica e i requisiti applicabili. I servizi che scegli di connettere in modo indipendente, incluso un assistente AI di terze parti o un server auto-ospitato, sono soggetti ai propri termini. Mapsake non autorizza mai un servizio connesso a utilizzare i tuoi dati di viaggio per scopi pubblicitari o di profilazione non correlati.

## Bambini

L'app non è rivolta a bambini di età inferiore a 13 e non raccoglie intenzionalmente informazioni personali da essi.

## Modifiche

Se questa politica cambia, aggiorneremo la data sopra e pubblicheremo la nuova versione qui. Le modifiche sostanziali saranno riflesse nell'app, se necessario.

## Mappe condivise create con il browser.

Il creatore di mappe di viaggio salva le bozze nel tuo browser. La condivisione pubblica il nome del luogo selezionato, la posizione, lo stato dell'elenco, il titolo della mappa, il tema e la proiezione come snapshot pubblico. Chiunque abbia il link breve può visualizzarlo o esaminarlo per importarlo in Mapsake. Il browser che crea il link conserva la sua chiave di pubblicazione localmente. La disattivazione disabilita il link e il suo codice QR di importazione; le immagini salvate in precedenza o le copie importate rimangono con i loro destinatari. Le selezioni di posizione, i titoli e le chiavi di disattivazione non vengono inviati all'analisi.

## Contatto.

[pagina di supporto](https://mapsake.app/it/support)
