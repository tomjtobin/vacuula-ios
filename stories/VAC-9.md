# VAC-9 — Gli avvisi del D7 si leggono

Status: ready  
Branch: `story/VAC-9-readable-d7-alerts`

## Storia

Come proprietario voglio capire partenza, fine, problema, batteria e rientro in base.

## Criteri di accettazione

- Gli eventi che il D7 invia davvero hanno titolo e dettaglio in inglese, con la stanza quando il messaggio la contiene.
- Un problema (non partito, batteria, stanza irraggiungibile) si distingue da un avvio normale.
- Un codice nuovo resta leggibile e non sostituisce lo stato attuale del robot.

## Note

- Oggi un codice sconosciuto diventa “Robot update”.
- Le stringhe restano in inglese, come il resto dell’app.
