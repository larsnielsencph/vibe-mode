# VibeMode 1.1 på din Mac

VibeMode ligger i menulinjen. Månen viser Normal, lynet viser Vibe, og en advarselstrekant betyder, at appen ikke har kunnet bekræfte gendannelsen af dvale.

Appen er beregnet til MacBook Air med Apple Silicon og macOS 14 eller nyere. Brug Xcode med Swift 6 til at bygge appen. Projektet er testbygget med Xcode 27.3. Du kan bruge lokal signering uden en betalt udviklerkonto.

## Hvis du allerede bruger VibeMode

1. Vælg **Normal mode** i den nuværende app. Tjek dvale under **Settings → Power**.
2. Afslut med **Quit VibeMode**. Installationen stopper, hvis appen stadig kører, eller en session fra version 1.1 afventer gendannelse.
3. Byg den nye version som beskrevet nedenfor. Installationen gemmer en kopi af den tidligere app og skriver placeringen i Terminal.
4. Åbn **Settings → Power**. Hvis du har den gamle hjælper, kan du vælge **Install or replace helper** for at begrænse adgangen til din konto eller **Remove helper** for at fjerne den. De tidligere systemrettigheder ændres først, når du godkender det.

## Byg og installér

Installer Xcode, åbn det én gang, og lad installationen af ekstra komponenter blive færdig. Hent den ønskede version fra [GitHub](https://github.com/larsnielsencph/vibe-mode) og åbn projektmappen i Terminal. Se efter `VibeMode.xcodeproj` og versionsnummer 1.1 i denne vejledning.

```sh
./scripts/test.sh
./scripts/install-local.sh
```

Den første kommando tester koden uden at starte appen. Den anden bygger appen, kontrollerer signaturen og placerer den i Programmer. Du kan også åbne Xcode-projektet og vælge **Product → Test**.

## Start en session

1. Opret forbindelse til Wi-Fi eller iPhone-hotspot. VibeMode kan holde Wi-Fi tændt, hvis det er tændt fra starten. En åben forbindelse garanterer ikke, at opgaven kører videre.
2. Tilføj de programmer, du vil beholde, under **Settings → Allowlist**. Husk også editoren eller terminalen, hvis den har startet en server i en underproces.
3. Vælg **Vibe mode**. Hvis du har slået bekræftelse til, kan du gennemgå listen, før VibeMode beder almindelige programmer om at afslutte. De kan bede dig om at gemme. VibeMode springer hjælpeprocesser med macOS-status `accessory` over. Hvis listen over åbne porte er usikker, lader appen alle programmer være åbne.
4. Hvis du mangler den nye hjælper, kan du vælge mellem de to muligheder nedenfor. Annullering af godkendelsen stopper skiftet.

**Temporary only** bruger en udokumenteret funktion i macOS til at holde computeren vågen med lukket låg. Funktionen kan ændre sig efter en macOS-opdatering. Denne mulighed installerer ingen varige rettigheder.

**Install helper** kræver administratorgodkendelse. Hjælperen kan ændre den fælles dvaleindstilling og gendanne den efter en afbrudt session. Gennemgå gerne [installationsscriptet](scripts/install-passwordless-pmset.sh). Reglen i `/etc/sudoers.d/vibemode` gælder kun de to handlinger og din konto. Andre processer på samme konto kan også kalde dem. Touch ID eller login på din Mac beskytter manuelle skift i appen. Automatisk gendannelse sker uden en dialog.

Ved kritisk varme eller ved batterigrænsen uden oplader forsøger appen selv at skifte til Normal. Standardgrænsen er 15 %. Stil Mac’en på en stabil flade med god ventilation. Undgå drift i en lukket taske.

## Hvis dvale ikke kan bekræftes

Åbn **Settings → Power**. Værdien 1 betyder, at systemets dvale er slået fra. En anden app kan have slået den fra før VibeMode. Version 1.1 ændrer kun en vedvarende indstilling tilbage, hvis hjælperen markerede skiftet. Ved en gammel, afbrudt session fra version 1.0 kan du blive nødt til at kontrollere indstillingen selv.

```sh
pmset -g
```

Hvis du selv vil genaktivere dvale for hele Mac’en, kan du køre følgende i Terminal.

```sh
sudo pmset -a disablesleep 0
pmset -g
```

Vælg derefter **Retry sleep restoration**. Ved fortsatte fejl skal du holde Mac’en ventileret og kontrollere hjælperen. En markeret session kontrolleres igen ved næste appstart. Hjælperens opstartsjob er beregnet til at forsøge gendannelse ved næste genstart.

## Afinstallér

Gendan dvale og kontrollér resultatet. Slå **Launch VibeMode at login** fra, vælg **Settings → Power → Remove helper**, afslut appen og flyt den til papirkurven. En eventuel sikkerhedskopi af den tidligere app kan du fjerne separat.
