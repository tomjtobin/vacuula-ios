# VAC-2 — L’app usa l’indirizzo che risponde

Status: done  
Branch: `story/VAC-2-connect-reachable-address`  
Dipende da: VAC-1

## Storia

Come utente voglio arrivare al robot sia in Wi-Fi di casa sia in VPN, e vedere quale strada è attiva.

## Criteri di accettazione

- All’avvio l’app prova prima Bonjour e l’indirizzo di casa, con un timeout breve. Se non rispondono, prova la VPN salvata.
- L’interfaccia dice se la connessione è di casa oppure via VPN.
- Se falliscono entrambi, vedo i due tentativi e posso correggere gli indirizzi.
- Un cambio di IP in casa non cancella l’indirizzo VPN.

## Note

- L’app non crea la VPN. Usa solo un indirizzo già raggiungibile dal telefono.
