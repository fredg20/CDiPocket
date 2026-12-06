# Philips CDi 0.5.2 pour Analogue Pocket

Cette version corrige une coupure du DVC quand le lecteur CD-i tente de réutiliser un tampon audio MPEG encore plein. Le cœur peut transmettre un paquet au décodeur jusqu’à **240 ms** en avance pendant la lecture. La FIFO audio comprimée passe à **16 Kio** et réserve **3 Kio** pour le prochain transfert.

Sur Pocket, les mires DVC NTSC et PAL se terminent avec image et son continus dans le cœur principal **CDi 0.5.2**, en région **Auto**. L’essai PAL a aussi réussi après un démarrage à froid. Sur le prototype 0.3.15, *Space Ace (USA)* a passé plusieurs scènes et un nouvel essai après un échec avec le même correctif.

## Installation

1. Utiliser une Analogue Pocket avec openFPGA **2.3 ou plus récent**.
2. Extraire `CDiPocket-0.5.2.zip` à la racine de la microSD.
3. Dans openFPGA, ouvrir **Philips CDi** et sélectionner **CDi 0.5.2**. Choisir le disque dans **Core Settings → CD-i Disc**.

Le paquet installe le cœur dans `Cores/Retr0Spect2.CDi` et les trois ROM dans `Assets/cdi/common/`. `boot0.rom` contient le BIOS de 512 Kio, `boot1.rom` le firmware SLAVE de 8 Kio et `boot2.rom` le firmware DVC de 128 Kio.

Le chargement direct accepte les BIN et les CUE monopistes `CDI/2352` ou `MODE2/2352` avec `INDEX 01 00:00:00`. Garder le BIN et le CUE dans le même dossier. Pour les disques multipistes et les CD audio, utiliser `tools/cue_to_cdip.py` dans l’archive des sources, puis placer le fichier CDIP dans `Assets/cdi/common/`.

Pour mettre à jour une installation `Retr0Spect2.CDi` existante, extraire le paquet au même endroit. La sauvegarde partagée se trouve dans `Saves/cdi/common/nvram.sav`.

## Fichiers de distribution

- `CDiPocket-0.5.2.zip` est le paquet openFPGA avec les trois ROM.
- `CDiPocket-0.5.2-sources.zip` contient le projet Quartus, les sources des firmwares MPEG, les licences et le guide de compilation.
- `SHA256SUMS.txt` contient les empreintes des deux archives. Sous PowerShell, utiliser `Get-FileHash -Algorithm SHA256` pour vérifier un téléchargement.

**Retr0Spect2** a créé ce port avec **Codex**, qui l’a assisté dans le développement, les essais sur Pocket et la préparation des releases. Le port s’appuie sur [CD-i MiSTer](https://github.com/MiSTer-devel/CDi_MiSTer/tree/56857f5a20f3acc73ee18066319fe7ad418f9905) et le [modèle openFPGA d’Analogue](https://github.com/open-fpga/core-template).
