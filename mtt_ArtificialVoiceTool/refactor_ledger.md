# mtt_ArtificialVoiceTool — refactor ledger

Obiettivo: script solo per Generate (invariato) + Convert OpenVoice simplificato;
Train, RVC, Jobs e remote nascosti; tutto in locale. Nascondere, non cancellare
(codice resta nel file, fuori dalla UI).

updated: 2026-12-06

## Decisioni (prese il 2026-12-06)

- [x] D1 — Convert: solo la character reference. L'actor reference esce dal
      pannello; se una era già salvata nelle settings la conversione continua a
      usarla (comportamento invariato, solo la scelta sparisce dalla UI).
- [x] D2 — Convert: tutti gli item selezionati, come ora.
- [x] D3 — "Then convert it with an RVC voice" si toglie da Generate: RVC
      sparisce del tutto dalla UI (Generate cambia solo per questo).
- [x] D7 — Pause rimosso dalla barra di stato: senza il pannello Jobs un job in
      pausa non avrebbe più un modo per ripartire dalla UI (iResume esistono solo
      in Train/Jobs, entrambi nascosti). Resta Cancel.

## Fase A — Barra pannelli e routing

- [x] A1 — `LIST.PANELS`: rimossi `train` e `jobs` (restano Generate, Convert).
- [x] A2 — `LIST.OLD_PANELS`: `train` e `jobs` mappati su `generate` (chi aveva
      quel pannello aperto viene rimandato a Generate).
- [x] A3 — `frame()`: la whitelist dei pannelli disegnabili perde `train` e
      `jobs` (qualunque valore resta va su Generate).

## Fase B — Tutto in locale

- [x] B1 — `remote_enabled` e `rvc_after` forzati a false, e `convert_engine`
      forzato a 'openvoice', subito dopo il caricamento delle settings (i valori
      salvati non vengono sovrascritti: tornano se le funzioni tornano).
      `remote.step`, `remote.line`, `remote_for` diventano inerti.
- [x] B2 — Verificato nel codice: `remote.line()` ritorna nil con remote spento
      (nessuna riga Remote PC in barra di stato) e il footer ricalcola l'altezza
      su `cfg.remote_enabled` (adesso false).

## Fase C — Pannello Convert (OpenVoice only)

- [x] C1 — `P.convert()`: rimossi combo engine, voice library RVC e ramo RVC;
      `P.openvoice()` eliminata (contenuto assorbito da `P.convert()`).
- [x] C2 — `P.convert()` riscritto come da D1: character reference + checkbox
      diritti + slider tau + tasto Convert (actor reference fuori dalla UI).
- [x] C3 — `start_conversion` invariato: con `convert_engine` forzato a
      'openvoice' prende sempre il ramo OpenVoice; il ramo RVC resta inerte.
- [x] C4 — `convert_blocker` invariato: con engine forzato controlla solo
      OpenVoice; il ramo RVC e `remote.checking()` restano inerti.

## Fase D — Settings e Generate

- [x] D4 — `P.engines`: mostrati solo Kokoro, Qwen3-TTS, OpenVoice, Whisper.
      Nascosti: VoxCPM2, Seed-VC, RVC.
- [x] D5 — `P.settings`: rimossa la sezione "Remote PC"; tip dell'ingranaggio
      aggiornato.
- [x] D6 — Generate: rimossa la checkbox "Then convert it with an RVC voice" e i
      controlli RVC che follow; `rvc_after` forzato a false all'avvio.
- [x] D8 — Generate (Qwen design mode): rimosso il bottone "Train an RVC voice
      on it..." (portava al pannello Train, ora nascosto).

## Fase E — Rifiniture e note

- [x] E1 — Barra di stato: rimossi il tip "Details and log: Jobs." e il blocco
      Pause/Pause now (vedi D7).
- [x] E2 — Riferimenti interni: l'unico `set_cfg('panel', 'train')` rimasto è
      dentro `P.jobs` (pannello nascosto, inerte). Commento testuale del file
      aggiornato alla nuova struttura.
- [x] E3 — `.state.md` e `.md` aggiornati.
- [ ] E4 — Check: `luac -p` passato via `tools/check.sh` (anche dopo E5).
      Manca la prova in REAPER (da chiedere all'utente).
- [x] E5 — Barra di stato: rimossa la sezione idle (separatore + "Ready.").
      La barra si disegna solo quando ha qualcosa da mostrare (job, prep,
      messaggio); il footer ricalcola l'altezza (0 quando assente).
- [x] E6 — Rimossa la checkbox "I have commercial rights..." da Convert e
      l'intero stato `S.ov_rights` (reset in start_conversion, capture e combo).
      Il marcatore `[PH]` resta solo quando una reference stessa viene da un
      take `[PH]` (provenienza `.ph`).
- [x] E7 — Convert: rimossi i due paragrafi illustrativi (TextWrapped); il
      bottone si chiama "Convert Selected Items". Restano titoli di sezione,
      combo reference, contatore item, slider tau.

## Fuori scope (restano nel codice, non nella UI)

- Pannelli Train e Jobs, P.log, P.remote, dispatcher remote, voice library RVC,
  training, import .pth/.index, resume dei job: nessun codice cancellato in
  questo refactor. Un job interrotto alla chiusura resta in pausa su disco ma
  non ha più un modo per ripartire dalla UI (vedi D7).
## Fase F — Pannello Voices (libreria di voci OpenVoice)

- [x] F1 — Storage: `data_dir/voices/ov/<nome>/` con i WAV di reference e un
      `manifest.txt` che elenca i percorsi esatti scritti dal software (WAV +
      marker `.ph`). `load_ov_voices()` legge le cartelle; la voce = la cartella.
- [x] F2 — Pannello "Voices" (Generate | Voices | Convert): crea una voce con un
      nome, tabella delle voci (nome, n. reference, `[PH]`), pannello "Manage":
      "Add selected items" (renderizza ogni item selezionato, max 30 s, e ne
      aggiunge i percorsi al manifest), "Use in Convert", "Show in Finder",
      "Listen first", "Delete..." con popup di conferma.
- [x] F3 — Delete: rimuove solo i percorsi esatti del manifest, poi il manifest,
      poi la cartella (che resta se contiene altro: `os.remove` fallisce su
      cartella non vuota). Svuota anche `cfg.ov_voice` se puntava alla voce.
- [x] F4 — Convert: la combo character reference mostra solo le voci salvate
      (`cfg.ov_voice`); blocker: voce con almeno un WAV. `start_conversion`
      copia i WAV della voce nella cartella del job (`ov_ref_NN.wav`) e passa la
      lista come `ref_audio`. `RJ.files` pulisce i nuovi snapshot (e tiene
      `ov_target.wav` per i job vecchi). Loop remote `send()` list-safe.
- [x] F5 — Generate "Use as OpenVoice character": ora crea una voce vera
      (`use_as_ov_voice`) invece di salvare una reference `ov_target`.
- [x] F6 — Worker (`avt_worker.py`): `embedding()` accetta una lista (upstream
      `extract_se` media gli embedding); validazione `audio_info` per ogni file;
      check "output must not overwrite an input" list-safe; docstring aggiornato.
- [x] F7 — Check: `tools/check.sh` (luac -p ok; argcheck non eseguibile qui,
      corpus assente) e `py_compile` sul worker. `smoke.py` non eseguibile.
      Verificato in seguito sul sorgente installato (`envs/openvoice`):
      `extract_se` avvolge una stringa in lista e media — per un solo file è
      identico al flusso vecchio; la conversione è stocastica (`randn_like * tau`).
- [x] F9 — Rimozione della singola reference dal pannello gestione: riga per
      ogni WAV con Listen e Remove; `remove_ov_ref` riscrive prima il manifest
      senza le righe della reference (WAV + eventuale `.ph`, solo percorsi esatti
      del manifest) e solo dopo cancella i file.
- [x] F10 — Voce fantasma dopo Delete: la cartella lasciata da Finder
      (`.DS_Store`) faceva fallire `os.remove` della cartella e
      `load_ov_voices` la faceva riapparire come voce a 0 reference. Ora
      `load_ov_voices` salta le cartelle senza `manifest.txt` (il manifest è
      il registro di una voce).
- [x] F11 — Tab "Classic" (test A/B richiesto dall'utente): il flusso Convert
      pre-libreria voci — reference singola pinnata dall'item selezionato
      (`capture_conversion_ref('ov_target')`), `ref_audio` come stringa unica
      (ramo stringa del worker), niente attore, niente lista voci.
- [x] F12 — Convert usava in silenzio la reference attore (`ov_actor`, un clip
      Kokoro residuo in `reaper-extstate.ini`) come `src_ref` della conversione:
      OpenVoice V2 condiziona encoder/flow con `sid_src` (verificato nel
      sorgente installato `envs/openvoice/.../models.py` L492-498) e una
      sorgente sbagliata distorce l'output. Rimosso da `convert_blocker` e
      `start_conversion` (niente più `actor`, `placeholder`, `src_ref`);
      `ov_actor` resta nei DEFAULTS inattivo. Il tab Classic (F11), che non
      usava l'attore, ha funzionato bene: conferma della diagnosi.
- [ ] F8 — Prova in REAPER (da chiedere all'utente): creare una voce, aggiungere
      item, rimuovere una reference, convertire, cancellare una voce e verificare
      i file sul disco; e Convert con la voce salvata dopo la rimozione dell'attore.
