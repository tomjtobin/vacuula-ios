# VAC-3 — Faccio partire la pulizia di una stanza

Status: ready  
Branch: `story/VAC-3-start-room-cleaning`

## Storia

Come proprietario del D7 voglio scegliere una stanza e avviare la pulizia da lì.

## Criteri di accettazione

- Dalla scheda Robot scelgo una stanza della mappa attiva e premo Pulisci.
- Parte solo quella stanza. Il D7 pulisce una stanza per volta.
- Se il robot non è in base, la mappa non è attiva o non ci sono stanze, il pulsante è fermo e la frase dice perché.
- Senza zone configurate, un link apre la configurazione nel web.
- La conferma è lo stato del robot che diventa occupato.

## Note

- Le stanze sono zone già presenti sulla mappa. Disegnarle nell’app resta fuori da questo sprint.
