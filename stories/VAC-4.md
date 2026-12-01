# VAC-4 — Capisco se quella stanza è davvero partita

Status: ready  
Branch: `story/VAC-4-confirm-room-clean-started`  
Dipende da: VAC-3

## Storia

Come utente voglio un esito chiaro dell’avvio, e un secondo comando solo se lo chiedo io.

## Criteri di accettazione

- Entro pochi secondi vedo che la pulizia è in corso, oppure il motivo del rifiuto: robot non in base, stanza non più valida, robot occupato.
- Un timeout aggiorna lo stato e non rinvia il comando da solo.
- Il nome della stanza scelta resta visibile mentre la richiesta è in corso.
