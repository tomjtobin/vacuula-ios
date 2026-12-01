# VAC-5 — Modifico uno schedule del D7

Status: ready  
Branch: `story/VAC-5-edit-d7-schedule`

## Storia

Come proprietario del D7 voglio cambiare giorno, ora, potenza e stanza di un orario già salvato.

## Criteri di accettazione

- Ogni riga ha Modifica e si apre con i valori attuali, nome della stanza compreso se la zona esiste ancora.
- Il salvataggio aggiorna solo quell’orario e lascia gli altri com’erano.
- Dopo il salvataggio l’app rilegge lo schedule dal robot. Se non coincide, mostra la lista riletta e non ritenta da sola.
- Cancella resta un’azione a parte, con conferma.

## Note

- Oggi sul D7 si può aggiungere o cancellare un orario. Non si può aprirlo e correggerlo.
