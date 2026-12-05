# Philips CDi 0.5.1 pour Analogue Pocket

Cette version intègre la cartouche vidéo numérique Philips (DVC) au cœur principal. *Space Ace* a franchi en partie le passage qui provoquait auparavant une erreur de lecture. Les trois actions CD-i sont réassignables dans **Core Settings → Controls**, avec A, B et X par défaut.

La plateforme apparaît sous **Philips CDi** dans openFPGA. Le cœur est identifié par `Retr0Spect2.CDi`. **Video region** propose **Auto**, **PAL** et **NTSC**. Le lecteur redémarre quand la région change. **Reset core** permet aussi de le redémarrer en gardant le disque monté.

## Installation

1. Utiliser une Analogue Pocket avec openFPGA 2.3 ou plus récent.
2. Extraire `CDiPocket-0.5.1.zip` à la racine de la microSD. Le ZIP contient `Cores`, `Platforms` et les firmwares sous `Assets/cdi/common/`.
3. Lancer **Philips CDi** dans openFPGA. Après le menu Philips, choisir le disque dans **Core Settings → CD-i Disc**.

Les firmwares inclus sont `boot0.rom` (BIOS, 512 Kio), `boot1.rom` (SLAVE, 8 Kio) et `boot2.rom` (cartouche vidéo DVC, 128 Kio).

Le chargement direct accepte les BIN et les CUE monopistes `CDI/2352` ou `MODE2/2352` avec `INDEX 01 00:00:00`. Garder le BIN et le CUE dans le même dossier. Pour les disques multipistes et les CD audio, utiliser `tools/cue_to_cdip.py` dans l’archive des sources, puis placer le fichier CDIP dans `Assets/cdi/common/`.

## Mise à jour depuis `Developer.CDi`

Sauvegarder `Saves/cdi/common/nvram.sav` avant l’installation. Pour reprendre les réglages et les préréglages, déplacer les anciens dossiers `Developer.CDi` vers `Retr0Spect2.CDi` sous `Settings` et `Presets`, s’ils existent. Retirer ensuite l’ancien `Cores/Developer.CDi` pour éviter un doublon. En jeu, enregistrer puis utiliser **Quit** dans le menu Pocket pour écrire la NVRAM sur la carte.

## Compatibilité et validations

Les essais matériels couvrent le passage de *Space Ace* qui coupait, les réglages PAL et NTSC et la réassignation des boutons. Les mires DVC complètes, la lecture de CD audio et la reprise d’une sauvegarde après relance restent à valider sur Pocket pour cette version. La lecture native des CHD et des CUE multipistes reste à faire.

## Fichiers de la release

- `CDiPocket-0.5.1.zip` est le paquet à installer sur la microSD, avec les trois ROM. Les images de disques sont à fournir séparément.
- `CDiPocket-0.5.1-sources.zip` contient le projet Quartus, les sources des firmwares MPEG, les licences et les instructions de compilation.
- `SHA256SUMS.txt` contient les empreintes des deux archives. Sous PowerShell, utiliser `Get-FileHash -Algorithm SHA256` sur le fichier téléchargé et comparer le résultat.

**Retr0Spect2** a créé ce port avec **Codex**, qui l’a assisté dans le développement, les essais sur Pocket et la préparation des releases. Le port s’appuie sur [CD-i MiSTer](https://github.com/MiSTer-devel/CDi_MiSTer/tree/56857f5a20f3acc73ee18066319fe7ad418f9905) et le [modèle openFPGA d’Analogue](https://github.com/open-fpga/core-template).
