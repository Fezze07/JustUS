Dato che JustUS verrà distribuita tramite **APK direttamente dal tuo sito**, possiamo implementare un sistema di aggiornamento automatico completamente gestito dall'app, senza dipendere da Google Play.

Queste sono le cose da sistemare prima del lancio, in ordine di priorità.

# **Checklist pre-lancio JustUS**

## **1. GitHub Actions – Rilascio automatico APK**

- **Verificare l'intera workflow&#x20;**`release-android.yml`**:** assicurarsi che tutti gli step funzionino, inclusi controlli, build APK, firma, pubblicazione GitHub Release e aggiornamento del file remoto `app_version.json`.
- **Verificare i GitHub Secrets:** controllare che tutti i secrets necessari per firma Android e connessione SSH siano configurati correttamente.
- **Verificare gli artefatti:** assicurarsi che l'APK pubblicato sia effettivamente installabile e che package name, firma e versionCode siano corretti.

## **2. Flutter – Controllo aggiornamenti all'avvio**

Priorità critica

- **Spostare il controllo nella fase di avvio:** attualmente viene eseguito dalla `HomepageScreen`. Deve essere spostato nel flusso iniziale, prima della navigazione verso login o homepage.
- **Controllare la versione a ogni avvio:** ogni volta che l'utente apre JustUS, deve essere verificata la disponibilità di una nuova versione.
- **Gestire correttamente gli errori di rete:** se il server non è raggiungibile, non deve verificarsi un crash o un blocco permanente dell'app. Bisogna distinguere questo caso dagli aggiornamenti obbligatori.
- **Verificare il confronto delle versioni:** utilizzare correttamente `versionCode`/build number, evitando confronti basati esclusivamente sulla versione testuale.

## **3. Flutter – Download e installazione APK**

- **Implementare il download interno dell'APK:** non aprire semplicemente il browser esterno. L'app deve scaricare direttamente il nuovo APK.
- **Mostrare il progresso del download:** percentuale, dimensione scaricata ed eventuali errori.
- **Verificare l'integrità dell'APK:** controllare almeno il checksum SHA-256 prima di procedere all'installazione.
- **Avviare l'installazione Android:** utilizzare un sistema compatibile con l'installazione di APK esterni, tramite il package installer di Android.
- **Gestire il permesso di installazione:** accompagnare l'utente ad autorizzare JustUS come fonte di installazioni sconosciute.
- **Gestire l'installazione e il ritorno nell'app:** dopo l'installazione, l'app deve poter essere riaperta normalmente senza perdere la sessione dell'utente.
- **Gestire APK non validi o installazioni fallite:** mostrare un messaggio chiaro e permettere di riprovare.

## **4. Aggiornamenti obbligatori e facoltativi**

- **Aggiornamento obbligatorio (**`force_update`**):** l'utente non deve poter saltare l'aggiornamento o accedere alle funzionalità dell'app.
- **Aggiornamento facoltativo:** consentire di scegliere tra aggiornare e continuare a utilizzare l'app.
- **Versione minima supportata (**`min_build`**):** impedire l'accesso quando la versione installata è inferiore alla versione minima consentita.
- **Evitare dialog duplicati:** durante download e installazione non devono apparire più richieste contemporaneamente.

## **5. Test end-to-end prima del lancio**

Obbligatorio

Bisogna testare l'intero processo su un dispositivo Android reale.

| Test                           | Risultato atteso             |
| ------------------------------ | ---------------------------- |
| Prima installazione            | APK installato correttamente |
| Nessuna nuova versione         | Accesso normale              |
| Nuova versione disponibile     | Dialog aggiornamento         |
| Aggiornamento facoltativo      | Possibilità di saltare       |
| Aggiornamento obbligatorio     | Accesso bloccato             |
| Download APK                   | Download completato          |
| APK con checksum errato        | Installazione impedita       |
| Installazione nuova versione   | Aggiornamento riuscito       |
| Riavvio applicazione           | Sessione e dati conservati   |
| Server temporaneamente offline | Nessun crash                 |

## **Architettura finale desiderata**

**GitHub Actions**

Build + firma APK

**GitHub Releases**

APK della nuova versione

**Server JustUS**

`app_version.json`

Versione, build, URL APK, SHA-256, force update

**Flutter – UpdateService**

Controllo automatico all'avvio

**Download APK interno**

Progresso + verifica SHA-256

**Android Package Installer**

Autorizzazione + installazione aggiornamento

**Un'ultima considerazione importante:** per mantenere l'aggiornamento automatico affidabile, tutti gli APK devono essere firmati con lo stesso certificato Android e mantenere lo stesso application ID. Inoltre, il server dovrebbe pubblicare i metadati della nuova versione solo dopo aver verificato che l'APK sia stato caricato correttamente.

Il mio consiglio è di completare prima i punti 1, 2 e 3, poi eseguire il test end-to-end. Non considererei sufficiente una semplice build verde su GitHub: dobbiamo dimostrare che un utente con JustUS già installata riesca effettivamente ad aggiornarsi alla versione successiva.