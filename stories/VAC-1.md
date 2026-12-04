# VAC-1 — Salvo l’indirizzo di casa e quello in VPN

Status: done  
Branch: `story/VAC-1-save-home-and-vpn-addresses`

## Storia

Come proprietario voglio registrare un indirizzo di rete locale e un indirizzo VPN, così non li riscrivo a ogni cambio di rete.

## Criteri di accettazione

- In Impostazioni ci sono due campi, Casa e VPN. Ognuno accetta un IP o un hostname, con porta facoltativa.
- Ogni indirizzo si verifica da solo. Se il server risponde, il campo mostra la versione e il nome raggiunto. Se non risponde, l’errore resta su quel campo.
- I valori restano dopo la chiusura dell’app. Posso salvarne anche uno solo.
- La verifica non cambia il server a cui l’app è collegata e non configura la VPN.

## Note

- `/api/server` restituisce versione e fuso orario, non un nome di fantasia. Il nome mostrato è l’host che ha risposto.
- La scelta automatica tra casa e VPN è VAC-2.
- In demo gli indirizzi si salvano, ma il controllo non contatta la rete.
