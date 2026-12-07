# Philips CDi 0.5.3 pour Analogue Pocket

- Le sélecteur de disques s’ouvre au lancement. Avec le BIOS CD-i 200, choisir le CUE d’un jeu le lance directement.
- Les CUE monopistes peuvent référencer un BIN ou un ISO brut Mode 2 à secteurs de 2 352 octets. Le fichier image doit se trouver à côté du CUE. Les CDIP restent disponibles pour les disques multipistes et les CD audio.
- **Core Settings → Load CD-i Disc** permet de remplacer un disque pendant une partie. Le cœur signale le retrait et l’insertion au programme en cours.
- **Video region** permet de choisir **PAL (50 Hz)** ou **NTSC (60 Hz)**. La hauteur déclarée en entrelacé correspond désormais à celle d’un champ sur le Dock et en mode portable.

Le paquet reprend le bitstream de la **0.5.3-dev.11**, avec lequel deux jeux au format CUE/ISO ont fonctionné sur la Pocket, dont *Tetris (1992)(Philips)(EU-US)[!]*. Le démarrage direct du CUE/BIN de Tetris avait été confirmé en NTSC avec la 0.5.3-dev.10.

## Installation

1. Utiliser une Analogue Pocket équipée d’Analogue OS **2.3 ou plus récent**.
2. Extraire `CDiPocket-0.5.3.zip` à la racine de la microSD. Le cœur est installé dans `Cores/Retr0Spect2.CDi` et ses trois ROM dans `Assets/cdi/common/`.
3. Placer les disques dans `Assets/cdi/common/`, puis ouvrir **Philips CDi → CDi** dans openFPGA. Pour une image brute, sélectionner le CUE. Pour un CDIP, utiliser le menu Philips après chargement.

Pour enregistrer la NVRAM sur la carte, sauvegarder dans le jeu puis sélectionner **Quit** dans le menu Pocket. La sauvegarde partagée se trouve dans `Saves/cdi/common/nvram.sav`.

## Fichiers de distribution

- `CDiPocket-0.5.3.zip` contient le cœur openFPGA et les trois ROM.
- `CDiPocket-0.5.3-sources.zip` contient le projet Quartus, les sources des firmwares MPEG, les outils, les bancs de simulation et les licences.
- `SHA256SUMS.txt` contient les empreintes SHA-256 des archives.
