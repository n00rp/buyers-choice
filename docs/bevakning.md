# Bevakning av adresser

Köparen kan bevaka en adress och få veta när något nytt händer i närheten: ett nytt planarbete, när ett planarbete går till samråd, granskning, antagande eller laga kraft, när det går att lämna synpunkter, eller när en ny plan börjar gälla.

## Så fungerar det

```
GitHub Actions, varje morgon 06.30
  └─ scripts/bevakning/hamta.py   hämtar läget, jämför med gårdagen
       ├─ bevakning/lage.json               senaste läget
       ├─ portal/bevakning/planarbete.json  pågående och avslutat planarbete med läge
       └─ portal/bevakning/handelser.json   händelser det senaste året
  └─ scripts/bevakning/bygglov.py  läser stadens anslagstavla
       └─ portal/bevakning/bygglov.json   bygglovsärenden de senaste två åren (till appen)
  └─ scripts/bevakning/skicka.py  mejlar nya händelser inom vald radie
       └─ bevakning/skickat.json            vad som redan skickats (bara kontrollsummor)
  └─ committar ändrade filer till repot

GitHub Actions, fyra gånger per dag
  └─ scripts/bevakning/polis.py  hämtar polisens händelser i Göteborg
       └─ portal/bevakning/polis.json     händelser det senaste året (till appen)
  └─ committar ändrade filer till repot
```

Portalen har inget eget serverstöd. Under **Inför köpet › Bevakning** visas pågående planarbete och händelser runt adressen. Knappen **Bevaka adressen** sparar adressen i webbläsaren, och nya händelser markeras nästa gång köparen öppnar sidan.

## Källor

| Data | Källa |
| --- | --- |
| Planarbete: namn, skede (processteg), koordinat, tider för synpunkter, stadens uppdateringsnotiser | Göteborgs Stads databas för plan- och byggprojekt, `www5.goteborg.se/prod/fastighetskontoret/etjanst/planobygg.nsf`. Det är samma uppgifter som visas på projektsidorna på goteborg.se. Vyerna läses som XML med `?ReadViewEntries`. |
| Gällande planer | Stadsbyggnadskontorets WFS `planer-v3` |

Databasen är inte dokumenterad som öppen datatjänst, men den är öppen utan inloggning och används av stadens egna webbsidor. Om staden ändrar den kan skriptet sluta fungera, och då syns det som ett fel i Actions.

Cirka 5 procent av planarbetena saknar koordinat hos staden. För dem letas gatunamnet i projektets namn upp i adressregistret ("… vid Karl Johansgatan 130"). De märks "cirka" i portalen.

## Bygglov

Bygglov finns inte som öppna data. Staden kungör dem på sin [digitala anslagstavla](https://goteborg.se/wps/portal/start/kommun-och-politik/goteborgs-stads-anslagstavla), och Martin godkände 2026-12-28 att de två sidorna läses en gång per dag: ansökningar på grannehörande och beslut om lov och förhandsbesked.

- Staden tar ned anslagen efter ungefär fem veckor. Skriptet sparar dem i två år, så historiken växer från slutet av november 2026.
- Läget kommer från adressen i anslaget, annars från adresser med samma fastighetsbeteckning. Första dagen saknade 20 av 252 anslag läge, främst nya fastigheter utan adress. De sparas men visas inte.
- Bara uppgifter om ärendet sparas (diarienummer, åtgärd, fastighet, adress, beslut och datum).
- Om sidan ändras så att anslagen inte går att tolka avbryts skriptet utan att skriva över filen, och arbetsflödet blir rött.
- Appen visar ärenden inom 500 m under Planer i området. De ingår inte i mejlen.
- Notiser (`PermitWatch.swift`) ges för nya ansökningar och beslut inom 300 m från en sparad adress. Sista dagen att överklaga räknas som fyra veckor från att beslutet anslogs, enligt [stadens sida](https://goteborg.se/wps/portal/start/bygga-bo-och-leva-hallbart/bygga-riva-och-forandra/att-ta-del-av-beslut-och-overklaga-beslut). Notisen om en plan som är öppen för synpunkter säger att de behövs för att kunna överklaga senare, enligt [stadens beskrivning av planprocessen](https://goteborg.se/wps/portal/start/goteborg-vaxer/sa-planeras-staden/detaljplanering/detaljplaneprocessen).

## Polisens händelser

`scripts/bevakning/polis.py` körs fyra gånger per dag av arbetsflödet **Polishändelser** och skriver `portal/bevakning/polis.json`. Källan är [polisens öppna API](https://polisen.se/om-polisen/om-webbplatsen/oppna-data/api-over-polisens-handelser/). Martin valde 2026-12-28 att bygga detta för Göteborg.

- API:et anger bara länets mittpunkt. Platsen läses ut ur texten och slås upp bland gator, hållplatser och trakter som portalen redan har. Vid starten fick 84 av 130 händelser en plats. Namn som saknas läggs till i `ALIAS` i skriptet.
- Polisens text sparas inte, bara typ, tid, plats och länk. Polisen vill bli kontaktad innan texter återanvänds.
- Försvunna personer, sammanfattningar och meddelanden från presstjänsten tas inte med. Händelser sparas i ett år.
- Appen visar händelser inom 1 km eller i samma stadsdel, och kan ge en notis för sparade adresser (`Police.swift`). Olyckor och trafikärenden ger ingen notis.
- Händelserna är ett urval och ingen brottsstatistik. Det står i appen.

Tester: `python3 -m unittest discover -s scripts/bevakning`

## Parkering och städdagar

`scripts/bevakning/parkering.py` körs varje natt av arbetsflödet **Parkering** och skriver `portal/bevakning/parkering.json`. Källan är Göteborgs Stads öppna tjänst [Parkeringsplatser](https://data-portal.stadsmiljo.goteborg.se/product#product=parkeringsplatser) (CC0). Den kräver en gratis nyckel, som ligger i hemligheten `GBG_APPID`.

- Tjänsten svarar 404 utan `latitude`, `longitude` och `radius`.
- Städtiderna är text ("tisdagar klockan 09.00 - 12.00 udda veckor"). Skriptet gör om dem till regler som appen räknar datum från. Text som inte går att tolka visas som den är, utan påminnelse. Veckonumren följer ISO 8601.
- Tjänstens egna datum (`currentPeriodStart`) används inte. De är svensk tid men märkta som UTC.
- Zonens bokstav är området och siffran taxan. Ett n betyder parkering för boende på natten.
- **Här står bilen** (`ParkedCar.swift`): användaren väljer gatan med positionen, i kartan eller genom att söka. Notiserna kommer kl. 18 dagen före och en timme innan städningen börjar. Börjar den före kl. 7 kommer den sista kl. 21 kvällen före. Bilen glöms när städningen är över eller när användaren trycker på Bilen är flyttad.
- Appen (`Parking.swift`) visar allt inom 400 m och påminner kl. 18 dagen före. Påminnelserna schemaläggs i telefonen. Om staden ändrar en tid tas påminnelsen bort och användaren får en notis.

## Sätta igång mejlen

Mejlen skickas med vanlig SMTP. Lägg in följande under **Settings › Secrets and variables › Actions** i repot:

| Namn | Typ | Exempel |
| --- | --- | --- |
| `BEVAKNINGAR` | Secret | `[{"mejl": "kopare@example.se", "adress": "Vildkaprifolen 5", "radie": 1000}]` |
| `SMTP_HOST` | Secret | `smtp.gmail.com` |
| `SMTP_PORT` | Secret | `465` |
| `SMTP_USER` | Secret | ditt Gmail-konto |
| `SMTP_PASSWORD` | Secret | ett appösenord från Google-kontot (Säkerhet › Appösenord, kräver tvåstegsverifiering) |
| `MAIL_FROM` | Secret | t.ex. `Buyers Choice <ditt.konto@gmail.com>` |
| `PORTAL_URL` | Variable (valfri) | adressen där portalen ligger, för länkar i mejlet |

Mejladresserna ligger bara i hemligheten, aldrig i repot. Utan `SMTP_HOST` skickas inget.

Första gången en bevakning körs får köparen ett välkomstmejl med pågående planarbete i närheten. Därefter kommer ett mejl bara när något nytt har hänt. Mejlet avslutas med att man svarar för att sluta bevaka. Ta då bort raden ur `BEVAKNINGAR`.

## Prova

```bash
python3 scripts/bevakning/hamta.py
echo '[{"mejl":"test@example.se","adress":"Kungsportsavenyen 10","radie":1500}]' > /tmp/bev.json
python3 scripts/bevakning/skicka.py --bevakningar /tmp/bev.json --torrkorning
# mejlen hamnar i utskick/ som .html och .txt
```

I GitHub kan arbetsflödet **Bevakning** köras för hand (Actions › Bevakning › Run workflow). Kryssa i *torrkörning* för att få mejlen som en nedladdningsbar fil i stället för att skicka dem.

## Nästa steg

- Självanmälan i portalen, med bekräftelse och avanmälan via länk. Kräver en liten backend.
- Bygglov i mejl, och i fler kommuner. Borås, Gävle, Helsingborg och Partille har också digitala anslagstavlor.
