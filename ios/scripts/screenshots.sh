#!/bin/bash
# Tar skärmbilder av appen i simulatorn. Används av .github/workflows/ios.yml.
# Användning: scripts/screenshots.sh <simulator-id> <sökväg till BuyersChoice.app> <utkatalog> [data-url]
# Med data-url läser appen JSON-filerna därifrån (t.ex. grenen som byggs) i stället för GitHub Pages.
set -euo pipefail
SIM="$1"; APP="$2"; OUT="$3"; DATA="${4:-}"
BUNDLE=se.buyerschoice.app
mkdir -p "$OUT"
xcrun simctl boot "$SIM" 2>/dev/null || true
xcrun simctl bootstatus "$SIM" -b
xcrun simctl status_bar "$SIM" override --time "9:41" --batteryState charged --batteryLevel 100 --cellularBars 4 --wifiBars 3 || true
xcrun simctl install "$SIM" "$APP"
xcrun simctl privacy "$SIM" grant location "$BUNDLE" || true

# Väntar tills appen har loggat att den laddat klart. Hur lång tid det tar beror på datorn i molnet.
ready() { # logg, text
  for _ in $(seq 90); do
    grep -q "$2" "$1" 2>/dev/null && return 0
    sleep 1
  done
  echo "Inte klar efter 90 s: $1"
}

shot() { # namn, väntetid efter laddningen, launch-argument …
  local name="$1" wait="$2"; shift 2
  xcrun simctl terminate "$SIM" "$BUNDLE" 2>/dev/null || true
  local extra=()
  if [ -n "$DATA" ]; then extra=(-uiData "$DATA"); fi
  xcrun simctl launch --stdout="$OUT/$name.log" --stderr="$OUT/$name.log" "$SIM" "$BUNDLE" "$@" ${extra[@]+"${extra[@]}"} >/dev/null
  case " $* " in
    *" -uiOpen "*) ready "$OUT/$name.log" "Rapport: laddad" ;;
    *) ready "$OUT/$name.log" "Data klar" ;;
  esac
  sleep "$wait"
  # Har appen kraschat sparas kraschrapporten bredvid skärmbilden.
  for f in "$HOME"/Library/Logs/DiagnosticReports/BuyersChoice*.ips; do
    [ -e "$f" ] && mv "$f" "$OUT/$name-krasch.ips" && echo "Krasch: $name"
  done
  xcrun simctl io "$SIM" screenshot "$OUT/$name.png" >/dev/null
  echo "Skärmbild: $name"
}

shot 01-start 12
shot 02-rapport 12 -uiOpen "Linnégatan 20"
shot 03-plan 10 -uiOpen "Linnégatan 20" -uiSection fastighet
shot 04-miljo 10 -uiOpen "Linnégatan 20" -uiSection miljo
shot 05-omradet 10 -uiOpen "Linnégatan 20" -uiSection omradet
shot 06-service 10 -uiOpen "Linnégatan 20" -uiSection service
shot 07-fragor 10 -uiOpen "Linnégatan 20" -uiSection fragor
shot 08-partille 12 -uiOpen "Partille:Fröjas backe 10"
shot 09-fragor-brf 10 -uiOpen "Linnégatan 20" -uiSection fragor -uiForm bostadsratt
shot 10-oversikt 10 -uiOpen "Skogshyddegatan 33" -uiSection oversikt
shot 11-karta-plan 14 -uiOpen "Linnégatan 20" -uiMap shape
shot 12-karta-planarbete 14 -uiOpen "Linnégatan 20" -uiMap work
shot 13-boras-rapport 16 -uiOpen "Borås:Brodalsgatan 17E"
shot 14-boras-plan 14 -uiOpen "Borås:Brodalsgatan 17E" -uiSection fastighet
shot 15-boras-miljo 14 -uiOpen "Borås:Brodalsgatan 17E" -uiSection miljo
shot 16-boras-omradet 14 -uiOpen "Borås:Brodalsgatan 17E" -uiSection omradet
shot 17-boras-service 14 -uiOpen "Borås:Brodalsgatan 17E" -uiSection service
shot 18-boras-karta 18 -uiOpen "Borås:Brodalsgatan 17E" -uiMap shape
shot 19-partille-omradet 12 -uiOpen "Partille:Hagevägen 3" -uiSection omradet
shot 20-gavle-miljo 16 -uiOpen "Gävle:Drottninggatan 2" -uiSection miljo
shot 21-forening-tom 10 -uiOpen "Linnégatan 20" -uiSection forening
shot 22-forening-granska 14 -uiOpen "Linnégatan 20" -uiSection forening -uiBrf granska
shot 23-forening-resultat 10 -uiOpen "Linnégatan 20" -uiSection forening -uiForm bostadsratt -uiBrf visa
shot 24-forening-lagenhet 10 -uiOpen "Linnégatan 20" -uiSection foreningLagenhet -uiForm bostadsratt -uiBrf visa
shot 25-kostnad 10 -uiOpen "Linnégatan 20" -uiSection kostnad -uiForm bostadsratt -uiBrf visa -uiKostnad 1
shot 26-kostnad-villa 10 -uiOpen "Skogshyddegatan 33" -uiSection kostnad -uiForm villa -uiKostnad 1
shot 27-restid 14 -uiOpen "Linnégatan 20" -uiSection restid -uiRestid 1
shot 28-sol 14 -uiOpen "Linnégatan 20" -uiSection sol -uiSol 225
shot 29-visning 10 -uiOpen "Linnégatan 20" -uiSection fragor -uiForm bostadsratt -uiVisning 1
shot 30-jamfor 14 -uiCompare "Linnégatan 20|Eriksbergstorget 1|Partille:Hagevägen 3"
shot 32-bygglov 12 -uiOpen "Linnégatan 20" -uiSection bygglov
shot 33-karta-bygglov 14 -uiOpen "Linnégatan 20" -uiMap bygglov
shot 34-polis 12 -uiOpen "Linnégatan 20" -uiSection polis
shot 35-parkering 12 -uiOpen "Linnégatan 20" -uiSection parkering
shot 36-staddagar 12 -uiOpen "Linnégatan 20" -uiSection stad
shot 37-parkeringar 12 -uiOpen "Linnégatan 20" -uiSection parkeringar
shot 38-karta-standard 14 -uiOpen "Linnégatan 20" -uiMap ja
shot 39-karta-parkering 14 -uiOpen "Linnégatan 20" -uiMap ja -bc-karta '("parkering", "boende", "stad")'
shot 40-karta-risk 16 -uiOpen "Linnégatan 20" -uiMap ja -bc-karta '("oversvamning", "skyfall", "ebh")'
shot 41-karta-buller 16 -uiOpen "Linnégatan 20" -uiMap ja -bc-karta '("buller")'
shot 42-karta-allt 18 -uiOpen "Linnégatan 20" -uiMap ja -bc-karta '("planerat", "planarbete", "bygglov", "skola", "forskola", "butik", "hallplats", "parkering", "boende", "stad", "polis", "oversvamning", "skyfall", "buller", "ebh", "strandskydd", "ri_kultur")'
shot 43-karta-filter 16 -uiOpen "Linnégatan 20" -uiMap filter
shot 44-karta-boras 18 -uiOpen "Borås:Brodalsgatan 17E" -uiMap ja -bc-karta '("ebh", "strandskydd", "planerat", "skola")'
shot 45-bilen 12 -uiOpen "Linnégatan 20" -uiSection bilen -uiBil star
shot 46-bilen-valj 14 -uiOpen "Linnégatan 20" -uiSection bilen -uiBil valj
shot 47-karta-allt-vantan 40 -uiOpen "Linnégatan 20" -uiMap ja -bc-karta '("planerat", "planarbete", "bygglov", "skola", "forskola", "butik", "hallplats", "parkering", "boende", "stad", "polis", "oversvamning", "skyfall", "buller", "ebh", "strandskydd", "ri_kultur")'
shot 31-sparade 8 -uiTab saved -bc-saved '("Linnégatan 20", "Eriksbergstorget 1")'
