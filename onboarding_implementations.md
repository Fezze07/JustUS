# **Piano finale — Onboarding JustUS**

## **1. Logica definitiva del sistema**

L'onboarding rimane composto da tre schermate:

1. **Personal Onboarding:** configurazione personale.
2. **Couple Onboarding:** configurazione e conferma dei dati condivisi.
3. **Success Screen:** schermata «JustUS è pronto per voi».

L'onboarding inizia esclusivamente dopo che esiste una partnership in stato `accepted`.

Ogni partner completa autonomamente le proprie due fasi. Non deve aspettare che l'altro sia online.

### **Gestione dei due partner**

Supponiamo che A sia `user_id_1` e B sia `user_id_2`.

**Primo giorno**

1. A completa la configurazione personale.
2. A completa la configurazione condivisa, salvando emoji e anniversario.
3. Viene valorizzato `couple_onboarding_user_1_completed_at`.
4. B è offline.

**Giorno successivo**

1. B effettua il login e completa la propria configurazione personale, se necessario.
2. Il sistema rileva che `couple_onboarding_user_2_completed_at` è ancora `NULL`.
3. B viene indirizzato alla fase 2 e recupera emoji e anniversario dalla partnership.
4. Poiché il timestamp di A è valorizzato, compare il messaggio: «A ha già inserito questi valori. Procedi se sono corretti».
5. B conferma oppure modifica i valori. Viene valorizzato il timestamp di B.
6. B visualizza la schermata di successo.

Non serve un terzo timestamp condiviso: i due timestamp individuali sono sufficienti per stabilire se ciascun partner ha completato la fase.

# **2. Database Supabase**

Le modifiche riguarderanno esclusivamente le informazioni necessarie al nuovo onboarding.

## **2.1&#x20;**`user_profiles`

Aggiungere:

| Colonna                           | Tipo               | Default |
| --------------------------------- | ------------------ | ------- |
| `profile_onboarding_completed_at` | `TIMESTAMPTZ NULL` | `NULL`  |

Indica il completamento della configurazione personale dell'utente.

Non viene azzerato quando l'utente cambia partnership.

File: [user_profiles.sql](https://github.com/Fezze07/JustUS/blob/dev/supabase/schemas/public/tables/user_profiles.sql?utm_source=chatgpt.com)

## **2.2&#x20;**`partnerships`

Aggiungere esclusivamente queste due colonne:

| Colonna                                 | Tipo               | Default |
| --------------------------------------- | ------------------ | ------- |
| `couple_onboarding_user_1_completed_at` | `TIMESTAMPTZ NULL` | `NULL`  |
| `couple_onboarding_user_2_completed_at` | `TIMESTAMPTZ NULL` | `NULL`  |

Significato:

- `user_1` corrisponde a `partnerships.user_id_1`.
- `user_2` corrisponde a `partnerships.user_id_2`.

Ogni timestamp viene valorizzato alla prima conferma del rispettivo utente e non viene sovrascritto successivamente.

Entrambi appartengono alla partnership:

- Una partnership ripristinata conserva i timestamp.
- Una partnership eliminata perde i timestamp insieme alla propria riga.
- Una nuova partnership parte con entrambi i valori a `NULL`.

Non occorre alcun backfill: il database attualmente non contiene utenti reali.

File: [partnerships.sql](https://github.com/Fezze07/JustUS/blob/dev/supabase/schemas/public/tables/partnerships.sql?utm_source=chatgpt.com)

## **2.3&#x20;**`v_active_partnership`

Estendere la vista includendo:

- `couple_onboarding_user_1_completed_at`
- `couple_onboarding_user_2_completed_at`

Conservare tutti i campi già disponibili, in particolare:

- `partnership_id`
- `anniversary_date`
- `couple_emojis`
- `partner_id`
- `partner_display_name`
- `partner_profile_pic_url`
- `user_id_a`
- `user_id_b`

Non è necessario aggiungere altre colonne relative all'onboarding condiviso.

**Identificazione dell'utente corrente:** Flutter confronterà `AuthState.userId` con `user_id_a` e `user_id_b`.

Se corrisponde a `user_id_a`, il timestamp personale è quello di `user_1`; altrimenti, se corrisponde a `user_id_b`, è quello di `user_2`. L'altro timestamp identifica il partner.

La stessa distinzione sarà utilizzata nella schermata di coppia per determinare se mostrare il messaggio informativo.

File: [v_active_partnership.sql](https://github.com/Fezze07/JustUS/blob/dev/supabase/schemas/public/views/v_active_partnership.sql?utm_source=chatgpt.com)

# **3. RPC PostgreSQL**

Le funzioni saranno suddivise per responsabilità, evitando duplicazioni e mantenendo aggiornamenti atomici.

## **3.1 Profilo personale**

`profile_update_display_name(p_display_name)`

Aggiorna esclusivamente `user_profiles.display_name` per l'utente autenticato.

Sostituirà l'attuale aggiornamento diretto presente in `UserRepository.updateDisplayName()`.

`profile_complete_onboarding(p_display_name)`

È la funzione utilizzata per completare la fase 1.

Al suo interno:

1. Chiama `profile_update_display_name(p_display_name)`.
2. Aggiorna `profile_onboarding_completed_at` usando `COALESCE(profile_onboarding_completed_at, now())`.

Entrambe le operazioni avvengono nella stessa transazione.

Se una delle due fallisce, non viene registrato un completamento parziale.

## **3.2 Aggiornamento delle emoji condivise**

Creare:

`partnership_update_couple_emojis(p_partnership_id, p_couple_emojis)`

Responsabilità:

- Verificare che l'utente autenticato appartenga alla partnership.
- Verificare che sia accettata.
- Aggiornare esclusivamente `partnerships.couple_emojis`.

Questa RPC sarà utilizzata anche dalle successive modifiche effettuate in `ProfileScreen`.

## **3.3 Aggiornamento dell'anniversario**

Creare:

`partnership_update_anniversary_date(p_partnership_id, p_anniversary_date)`

Responsabilità:

- Verificare che l'utente autenticato appartenga alla partnership.
- Verificare che sia accettata.
- Aggiornare esclusivamente `partnerships.anniversary_date`.

Anche questa RPC sarà utilizzata da `ProfileScreen`.

## **3.4 Completamento del couple onboarding**

Mantenere la funzione concordata:

`partnership_complete_onboarding(p_partnership_id, p_couple_emojis, p_anniversary_date)`

Questa funzione dovrà:

1. Identificare l'utente autenticato.
2. Verificare che appartenga alla partnership accettata.
3. Chiamare `partnership_update_couple_emojis(...)`.
4. Chiamare `partnership_update_anniversary_date(...)`.
5. Impostare il timestamp individuale corretto, utilizzando `COALESCE(..., now())`.

La scelta del timestamp sarà effettuata in base all'identità dell'utente:

```
CASE
  WHEN user_current_id() = user_id_1
    THEN couple_onboarding_user_1_completed_at
  WHEN user_current_id() = user_id_2
    THEN couple_onboarding_user_2_completed_at
END
```

La logica effettiva dovrà naturalmente aggiornare la colonna corrispondente, senza modificare quella dell'altro partner.

### **Perché questa struttura è importante**

Le due RPC atomiche per le impostazioni condivise diventano le uniche funzioni responsabili dell'aggiornamento delle rispettive colonne.

La RPC di completamento le riutilizza, aggiungendo la registrazione della conferma individuale.

PostgreSQL esegue tutto nella stessa transazione esterna: se una delle chiamate fallisce, anche gli aggiornamenti precedenti vengono annullati.

Quindi:

- `ProfileScreen` utilizza le due RPC indipendenti.
- Couple Onboarding utilizza `partnership_complete_onboarding`.
- Non duplichiamo la logica di aggiornamento dei dati.

### **Sicurezza**

Tutte le RPC devono rispettare l'attuale modello di sicurezza:

- Solo utenti autenticati.
- Identificazione mediante `public.user_current_id()`.
- Verifica dell'appartenenza alla partnership.
- Verifica dello stato `accepted`.
- Nessuna modifica dei membri, dello stato o dei campi di cancellazione della partnership.

# **4. Flutter — Modelli e repository**

## **4.1 Modello&#x20;**`User`

File: [auth_models.dart](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/auth/auth_models.dart?utm_source=chatgpt.com)

Aggiungere `profileOnboardingCompletedAt`.

Aggiornare:

- Costruttore.
- `fromJson()`.
- `toJson()`.
- `toCacheJson()`.
- `copyWith()`.

Aggiornare anche la query di `UserRepository.fetchProfile()` affinché recuperi il nuovo campo da `user_profiles`.

## **4.2 Modello&#x20;**`PartnershipResponse`

File: [partnership_models.dart](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/partnership/partnership_models.dart?utm_source=chatgpt.com)

Mantenere i campi esistenti:

- `anniversaryDate`
- `coupleEmojis`
- `userIdA`
- `userIdB`
- Informazioni del partner.

Aggiungere:

- `coupleOnboardingUser1CompletedAt`
- `coupleOnboardingUser2CompletedAt`

Aggiornare costruttore, `fromJson()` e `copyWith()`.

Non introdurre `coupleOnboardingCompletedAt`.

## **4.3 UserRepository**

Implementare i metodi per richiamare:

- `profile_update_display_name`
- `profile_complete_onboarding`

Sostituire l'attuale aggiornamento diretto del display name con la prima RPC.

## **4.4 PartnershipRepository**

Implementare i metodi per richiamare:

- `partnership_update_couple_emojis`
- `partnership_update_anniversary_date`
- `partnership_complete_onboarding`

I due metodi già presenti per aggiornare anniversario ed emoji dovranno utilizzare le nuove RPC anziché aggiornare direttamente la tabella.

Dopo le operazioni condivise, gestire l'invalidazione della cache e il recupero dei dati aggiornati.

Riferimenti:

- [UserRepository](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/settings/user_repository.dart?utm_source=chatgpt.com)
- [PartnershipRepository](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/partnership/partnership_repository.dart?utm_source=chatgpt.com)
- [ProfileState](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/settings/profile_state.dart?utm_source=chatgpt.com)

# **5. Fase 1 — Personal Onboarding**

Nuova schermata dedicata alla configurazione personale.

## **Elementi**

| Elemento        | Comportamento                   |
| --------------- | ------------------------------- |
| Welcome message | Messaggio generico di benvenuto |
| Display name    | Modificabile, precompilato      |
| Profile photo   | Facoltativa                     |
| Language        | Lingua dell'app                 |
| Theme           | Light / Dark                    |
| Notifications   | Toggle ON / OFF                 |

Non aggiungere altre preferenze.

## **Riutilizzo dei componenti esistenti**

| Funzionalità   | Componente                                  |
| -------------- | ------------------------------------------- |
| Nome e profilo | `ProfileState`                              |
| Foto           | `MediaPickerService`, `PhotoCropScreen`, R2 |
| Lingua         | `LanguageProvider`                          |
| Tema           | `ThemeProvider`                             |
| Notifiche      | `NotificationService`, `StorageService`     |

La foto rimane facoltativa e utilizza il flusso di caricamento già esistente.

## **Pulsante Continue**

Quando viene premuto:

1. Validare il nome.
2. Salvare lingua e tema.
3. Salvare lo stato delle notifiche, se attivate.
4. Caricare la foto se selezionata.
5. Richiamare `profile_complete_onboarding(p_display_name)`.
6. Dopo il successo, procedere alla fase 2.

Non segnare la fase come completata in caso di fallimento delle operazioni necessarie.

# **6. Notifiche — Richiesta del permesso su richiesta**

Attualmente `NotificationService.init()` richiede automaticamente i permessi.

In particolare:

- `_requestRemoteNotificationPermission()` viene invocata durante `init()`.
- `initLocalNotifications()` su Android richiama `requestNotificationsPermission()`.

Dovremo separare l'inizializzazione tecnica delle notifiche dalla richiesta del permesso OS.

### **Nuovo comportamento**

**L'utente attiva il toggle**

Verifica dello stato dei permessi OS

Consentito

Salvataggio ON e sincronizzazione backend.

Negato

Toggle OFF e nessuna attivazione.

Il comportamento dovrà essere lo stesso nell'onboarding e nel `ProfileScreen`.

Inoltre, `StorageService.getNotificationsEnabled()` deve avere `false` come valore predefinito, perché una nuova installazione non deve attivare le notifiche automaticamente.

Non dimenticare di verificare che anche l'inizializzazione iOS non faccia comparire autonomamente il prompt.

Riferimenti:

- [NotificationService](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/core/notifications/notification_service.dart?utm_source=chatgpt.com)
- [StorageService](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/core/local_storage/storage_service.dart?utm_source=chatgpt.com)
- [ProfileScreen](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/settings/screens/profile_screen.dart?utm_source=chatgpt.com)

# **7. Fase 2 — Couple Onboarding**

Creare una schermata separata.

## **Layout**

Nella parte superiore:

- Nome dell'utente.
- Foto dell'utente.
- Nome del partner.
- Foto del partner.

Quando manca un'immagine, utilizzare un avatar vuoto. Non obbligare nessuno a caricare una foto.

Al centro:

- Selettore emoji della coppia.
- Selettore anniversario.

Riutilizzare `EmojiPickerSheet` e i componenti esistenti dove possibile.

## **7.1 Come identificare la fase dell'utente**

La schermata riceve `PartnershipResponse` e confronta:

`AuthState.userId` con `PartnershipResponse.userIdA` e `PartnershipResponse.userIdB`.

In base al risultato identifica:

- Timestamp dell'utente corrente.
- Timestamp del partner.

Se il proprio timestamp è `NULL`, la fase deve essere completata.

## **7.2 Se il partner non ha ancora completato**

Se il timestamp individuale del partner è `NULL`, la schermata mostra i valori condivisi recuperati dal database, senza il messaggio di configurazione già completata dal partner.

L'utente può selezionare emoji e anniversario e confermare.

## **7.3 Se il partner ha già completato**

Se il timestamp individuale del partner è diverso da `NULL`:

1. Recuperare emoji e anniversario dalla vista.
2. Precompilare i controlli con i valori salvati.
3. Mostrare un messaggio informativo con il nome del partner.

Esempio:

*«Federico ha già inserito questi valori. Procedi se sono corretti.»*

Il nome sarà dinamico.

L'utente può confermare oppure modificare i valori.

## **7.4 Conferma**

Quando viene premuto il pulsante:

1. Chiamare `partnership_complete_onboarding(...)`.
2. Salvare emoji e anniversario tramite le due RPC interne.
3. Registrare il timestamp individuale corretto.
4. Procedere alla schermata di successo.

Il timestamp dell'altro partner non viene mai modificato.

# **8. Realtime — Aggiornamenti della schermata di coppia**

Questa parte deve integrarsi con il sistema esistente, senza introdurre una seconda infrastruttura Realtime.

Attualmente `RealtimeSyncService` gestisce gli aggiornamenti delle partnership attraverso `RefetchRealtimeHandler`.

Il percorso ottimizzato per gli aggiornamenti metadata-only chiama attualmente `ProfileState.refreshFromRealtime()`, senza garantire il refresh del `PartnershipResponse` contenuto in `PartnerState`.

Questo comportamento deve essere esteso.

### **Comportamento richiesto**

Quando A modifica o conferma la configurazione:

1. Il database aggiorna i valori.
2. Supabase Realtime invia l'evento.
3. Flutter recupera la versione aggiornata di `v_active_partnership`.
4. `PartnerState` riceve il nuovo `PartnershipResponse`.
5. La schermata della coppia aggiorna emoji e anniversario.
6. Vengono aggiornati i timestamp individuali.
7. Appare il messaggio informativo quando il timestamp del partner risulta valorizzato.

**Le modifiche locali dell'altro utente devono essere sovrascritte.**

Non serve mantenere uno stato separato per le modifiche locali non salvate: i dati più recenti ricevuti dal database diventano immediatamente i nuovi valori dei controlli.

Occorre mantenere coerenti anche `ProfileState` e la cache della partnership.

Riferimenti:

- [RealtimeSyncService](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/core/realtime/realtime_sync_service.dart?utm_source=chatgpt.com)
- [PartnerState](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/partnership/partner_state.dart?utm_source=chatgpt.com)
- [RefetchRealtimeHandler](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/core/realtime/refetch_realtime_handler.dart?utm_source=chatgpt.com)

# **9. Navigazione centralizzata**

La decisione sulla destinazione continuerà ad appartenere a:

`AuthNavigationUtils.determinePostAuthRouteName()`

File: [auth_navigation_utils.dart](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/shared/utils/auth/auth_navigation_utils.dart?utm_source=chatgpt.com)

## **Ordine dei controlli**

**1. Utente autenticato?**

No → LoginScreen

**2. Partnership accettata?**

No → PartnerScreen

**3.&#x20;**`profile_onboarding_completed_at`**&#x20;è NULL?**

Sì → Personal Onboarding

**4. Timestamp individuale del couple onboarding dell'utente è NULL?**

Sì → Couple Onboarding

Completato

**5. Altrimenti**\
MainShell

Il resolver sceglie il timestamp individuale corretto in base al ruolo dell'utente nella partnership.

In caso di errore nel recupero dei dati, non deve interpretare automaticamente il valore mancante come onboarding non completato: deve gestire l'errore senza instradare erroneamente l'utente.

## **Percorsi da aggiornare**

Oltre a Login e Splash:

**PartnerScreen**

- Accettazione dell'invito.
- Visualizzazione di un partner già associato.
- Ripristino della partnership dopo una cancellazione temporanea.

Tutti questi percorsi devono utilizzare il resolver invece di navigare direttamente a `MainShell`.

**Partner A già online**

Quando B accetta l'invito, A riceve la transizione attraverso Realtime.

Serve un listener/coordinatore a livello root che rilevi il passaggio a partnership accettata e richieda la navigazione tramite il resolver.

Non deve duplicare la logica di routing: deve soltanto rilevare il cambiamento e avviare la rivalutazione della destinazione. Occorre evitare navigazioni ripetute o doppie.

**MainShell**

Anche l'accesso diretto alla shell non deve consentire di aggirare fasi mancanti: eventuali ingressi alternativi devono rispettare lo stesso controllo centrale.

## **Nuove route**

Aggiungere a `AppRoutes` e `generateAppRoute`:

- `onboardingProfile`
- `onboardingCouple`
- `onboardingComplete`

Riferimenti:

- [AppRoutes](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/core/navigation/app_routes.dart?utm_source=chatgpt.com)
- [main.dart](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/main.dart?utm_source=chatgpt.com)

# **10. Fase 3 — Success Screen**

La schermata rimane esattamente quella concordata.

Titolo:

**JustUS è pronto per voi**

Tre pulsanti:

| Pulsante           | Destinazione |
| ------------------ | ------------ |
| Aggiungi foto ora  | Drive        |
| Cambia il tuo mood | Mood         |
| Home               | Homepage     |

Gli indici verificati in `MainShell` sono:

| Tab         | Indice |
| ----------- | ------ |
| Homepage    | `0`    |
| Game        | `1`    |
| Mood        | `2`    |
| Bucket List | `3`    |
| Drive       | `4`    |
| Favorites   | `5`    |
| Profile     | `6`    |

La schermata 3 viene visualizzata immediatamente dopo il completamento della fase 2.

Non aggiungiamo un timestamp per la schermata di successo. Se l'app viene chiusa prima di visualizzarla, al prossimo login il resolver porterà direttamente a `MainShell`.

Riferimento: [main_shell.dart](https://github.com/Fezze07/JustUS/blob/dev/Flutter/lib/features/home/screens/main_shell.dart?utm_source=chatgpt.com)

# **11. Test e verifiche**

## **Database**

- Corretto inserimento delle due colonne individuali.
- Aggiornamento del nome attraverso `profile_update_display_name`.
- Completamento personale atomico.
- Aggiornamento delle emoji tramite RPC dedicata.
- Aggiornamento dell'anniversario tramite RPC dedicata.
- Completamento couple onboarding con chiamata alle due RPC atomiche.
- `user_id_1` aggiorna esclusivamente il proprio timestamp.
- `user_id_2` aggiorna esclusivamente il proprio timestamp.
- Seconda conferma non modifica il timestamp originale del primo partner.
- Modifiche successive non riscrivono i timestamp.
- Utenti estranei e partnership non accettate vengono respinti.
- Rollback completo se una delle operazioni interne fallisce.
- Vista aggiornata con tutti i campi necessari.

## **Personal Onboarding**

- Nome precompilato e modificabile.
- Foto facoltativa.
- Salvataggio lingua e tema.
- Richiesta permesso notifiche solo quando il toggle viene attivato.
- Permesso negato: toggle torna OFF.
- Errore di salvataggio: fase non completata.
- `ProfileScreen` utilizza `profile_update_display_name` per le successive modifiche.

## **Couple Onboarding**

- Identificazione corretta di `user_1` e `user_2`.
- Avatar vuoti se non esistono foto.
- Precompilazione di emoji e anniversario.
- Messaggio dinamico quando il partner ha già completato.
- Conferma senza modifiche.
- Modifica dei valori condivisi.
- Aggiornamento Realtime anche mentre l'utente sta modificando i controlli.
- Partner offline che torna online il giorno successivo e recupera i valori precedenti.
- Conferma individuale corretta per entrambi.

## **Navigazione**

- Utente non associato: PartnerScreen.
- Entrambi i partner entrano nell'onboarding dopo l'accettazione.
- A già online viene indirizzato all'onboarding dopo l'accettazione da parte di B.
- Personal onboarding già completato: accesso diretto alla fase 2.
- Couple onboarding già completato dall'utente: MainShell.
- Logout/login: nessuna fase completata viene riproposta.
- Partnership ripristinata: timestamp conservati.
- Nuova partnership: timestamp individuali NULL.
- Nessun percorso diretto consente di saltare l'onboarding.
- I tre pulsanti della schermata finale aprono le tab corrette.

# **12. Suddivisione proposta per&#x20;**`todo.md`

La nuova attività sarà aggiunta come **Phase 45**, dopo l'attuale Phase 44.

Ho aggiornato la suddivisione per tenere distinti i lavori sulle RPC atomiche, la funzione composita, la schermata e il routing.

| Item      | Attività                                                                                                                              | Priorità |
| --------- | ------------------------------------------------------------------------------------------------------------------------------------- | -------- |
| **45.1**  | Aggiungere i due timestamp individuali a `partnerships`, il timestamp personale a `user_profiles` e aggiornare `v_active_partnership` | HIGH     |
| **45.2**  | Implementare `profile_update_display_name` e `profile_complete_onboarding`                                                            | HIGH     |
| **45.3**  | Implementare le RPC atomiche `partnership_update_couple_emojis` e `partnership_update_anniversary_date`                               | HIGH     |
| **45.4**  | Implementare `partnership_complete_onboarding` riutilizzando le due RPC atomiche                                                      | HIGH     |
| **45.5**  | Aggiungere test SQL per schema, RPC, autorizzazioni, timestamp e rollback                                                             | HIGH     |
| **45.6**  | Aggiornare `User`, `PartnershipResponse`, query e repository Flutter                                                                  | HIGH     |
| **45.7**  | Aggiornare `ProfileScreen` e `ProfileState` per utilizzare le nuove RPC                                                               | HIGH     |
| **45.8**  | Modificare la richiesta dei permessi notifiche e rendere il valore iniziale OFF                                                       | HIGH     |
| **45.9**  | Implementare la schermata Personal Onboarding                                                                                         | HIGH     |
| **45.10** | Implementare la schermata Couple Onboarding                                                                                           | HIGH     |
| **45.11** | Integrare gli aggiornamenti Realtime nella schermata di coppia                                                                        | HIGH     |
| **45.12** | Integrare il nuovo routing in `AuthNavigationUtils` e nei flussi di pairing                                                           | HIGH     |
| **45.13** | Implementare Success Screen e collegamenti alle tab esistenti                                                                         | MEDIUM   |
| **45.14** | Aggiungere test Flutter, verifiche end-to-end e aggiornare la documentazione                                                          | HIGH     |

Gli item saranno corredati da file coinvolti, dipendenze, attività concrete, test e criteri di accettazione.

# **13. Architettura finale attesa**

## **Supabase**

**user_profiles**

`profile_onboarding_completed_at`

`display_name`

**partnerships**

`couple_onboarding_user_1_completed_at`

`couple_onboarding_user_2_completed_at`

`couple_emojis`

`anniversary_date`

**v_active_partnership**

Espone i dati della coppia, entrambi i timestamp e l'identità dei due membri.

## **RPC**

**Profilo**

`profile_update_display_name`

`profile_complete_onboarding`

**Coppia**

`partnership_update_couple_emojis`

`partnership_update_anniversary_date`

`partnership_complete_onboarding`

## **Flutter**

**AuthNavigationUtils**

Decide la schermata in base ai timestamp e alla partnership.

Personal

Couple

Success

MainShell

**RealtimeSyncService**

Aggiorna i modelli e sincronizza i dati condivisi visualizzati dai due partner.

## **Risultato**

Con questa versione abbiamo:

- Solo due timestamp per il completamento individuale della fase di coppia.
- Identificazione esplicita di `user_1` e `user_2`.
- RPC atomiche riutilizzabili anche nelle impostazioni del profilo.
- Una RPC composita che mantiene l'atomicità dell'intero completamento.
- Realtime che sovrascrive i valori presenti nella schermata.
- Navigazione centralizzata e nessuna possibilità di saltare le fasi.
- Nessuna duplicazione dei flussi già implementati in JustUS.