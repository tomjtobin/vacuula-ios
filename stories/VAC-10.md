# VAC-10 — Quegli avvisi arrivano sul telefono

Status: ready  
Branch: `story/VAC-10-system-notifications`  
Dipende da: VAC-9

## Storia

Come proprietario voglio vedere l’evento del D7 nel Centro Notifiche, non solo aprendo l’app.

## Criteri di accettazione

- Al primo evento rilevante l’app chiede il permesso di notifica.
- Con il permesso, un evento nuovo del D7 compare nel Centro Notifiche e nel riepilogo in app.
- Aprire l’app da quella notifica porta all’evento.
- La cronologia già presente alla riconnessione non genera notifiche.
- Vale mentre l’iPhone ha una sessione col server, a casa o in VPN.

## Note

- La notifica con l’app chiusa e il telefono fuori dalla rete del server richiede lavoro sul server e resta fuori da questa storia.
