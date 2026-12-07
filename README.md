# Philips CDi pour Analogue Pocket

Cœur openFPGA du lecteur **Philips CD-i Mono I**, adapté de CD-i MiSTer par **Retr0Spect2**. La version **0.5.2** corrige les coupures de lecture MPEG audio sur la cartouche vidéo numérique (DVC). [Releases GitHub](https://github.com/fredg20/CDiPocket/releases)

## Installation

1. Utiliser une Analogue Pocket équipée d’openFPGA **2.3 ou plus récent**.
2. Extraire `CDiPocket-0.5.2.zip` à la racine de la microSD. Le cœur s’installe dans `Cores/Retr0Spect2.CDi` et la plateforme apparaît sous **Philips CDi**.
3. Placer ses images de disques dans `Assets/cdi/common/`. Dans openFPGA, lancer **Philips CDi**, attendre le menu Philips, puis choisir le disque dans **Core Settings → Load CD-i Disc**.

Le paquet 0.5.2 place les trois firmwares dans `Assets/cdi/common/`. Pour une installation manuelle, utiliser les noms et tailles suivants.

| Fichier | Taille | Rôle |
| --- | ---: | --- |
| `boot0.rom` | 512 Kio | BIOS principal requis |
| `boot1.rom` | 8 Kio | Firmware SLAVE requis |
| `boot2.rom` | 128 Kio | Cartouche vidéo DVC, facultative pour les titres Mono I |

### Mise à jour depuis `Developer.CDi`

Sauvegarder `Saves/cdi/common/nvram.sav`. Après avoir installé le nouveau paquet, déplacer les réglages et préréglages à conserver de `Developer.CDi` vers `Retr0Spect2.CDi` dans `Settings/` et `Presets/`, puis retirer l’ancien dossier `Cores/Developer.CDi` de la microSD. Le cœur continue d’utiliser la même sauvegarde partagée.

## Disques et réglages

| Format de disque | Chargement |
| --- | --- |
| BIN brut | En 0.5.2, sélectionner le fichier BIN. Depuis 0.5.3-dev.3, sélectionner le CUE qui le référence. |
| CUE monopiste | Sélectionner le CUE avec une piste `CDI/2352` ou `MODE2/2352` et `INDEX 01 00:00:00`. L’image `.bin` ou `.iso` à secteurs bruts de 2 352 octets doit se trouver à côté du CUE. |
| Disque multipiste ou CD audio | Convertir le CUE et ses BIN en CDIP, puis sélectionner le fichier `.cdip`. |

Le [convertisseur CUE vers CDIP](tools/cue_to_cdip.py) utilise Python 3.10 ou plus récent. Par défaut, le CDIP est créé à côté du CUE.

```sh
python tools/cue_to_cdip.py "Mon disque.cue"
```

- **Controls** permet de réassigner **Button 1**, **Button 2** et **Buttons 1 + 2**. Les boutons par défaut sont A, B et X. La croix de direction commande le pointeur.
- **Video region** permet de choisir **PAL (50 Hz)** ou **NTSC (60 Hz)**. Le lecteur redémarre lors d’un changement de région.
- Pour écrire la NVRAM sur la carte, enregistrer dans le jeu puis choisir **Quit** dans le menu Pocket.

Avec le BIOS CD-i 200, sélectionner le `.cue` au lancement du cœur pour démarrer directement le jeu. Ce démarrage a été validé sur la Pocket avec *Tetris (USA, Europe)* en **NTSC (60 Hz)** dans la version **0.5.3-dev.10**. Le chargement CUE/ISO a été validé sur la Pocket dans la version **0.5.3-dev.11** avec *Tetris (1992)(Philips)(EU-US)[!]* et un deuxième jeu. Pour un disque multipiste ou audio, choisir le `.cdip`, puis utiliser le menu Philips.

Pour changer de disque pendant une partie, utiliser **Load CD-i Disc**. Le lecteur signale le retrait et l’insertion au programme en cours. Le remplacement conserve le réglage vidéo sélectionné.

## État de la version 0.5.2

Sur Pocket, les mires DVC NTSC et PAL atteignent leur fin normale avec image et son continus sur le cœur principal. L’essai PAL a aussi été confirmé après un démarrage à froid. Plusieurs scènes de *Space Ace*, dont un nouvel essai après un échec, ont été vérifiées avec le correctif sur le prototype 0.3.15. La version 0.5.2 a aussi été validée en lecture, saut de piste et arrêt sur un CD audio et un disque mixte vidéo et CD audio au format CDIP. Une sauvegarde de *Link – The Faces of Evil* se recharge après **Quit** et relance, ainsi qu’après le passage d’**Auto** à **PAL (50 Hz)**. La prise en charge native des CHD et des CUE multipistes reste à faire.

## Compilation

Le projet [Quartus](src/fpga/ap_core.qpf) cible le Cyclone V de la Pocket. Utiliser **Quartus Prime Lite 25.1std** et Python 3.10 ou plus récent. Depuis la racine du projet, avec `quartus_sh` dans le `PATH`, lancer sous PowerShell.

```powershell
Push-Location src/fpga
quartus_sh --flow compile ap_core
Pop-Location
python experiments/dvc/package.py src dist/CDiPocket-0.5.2-local.zip --main
```

Le paquetage vérifie le placement et les marges TimeQuest avant de créer le ZIP openFPGA. L’archive `CDiPocket-0.5.2-sources.zip` de la release contient les sources des firmwares MPEG et la procédure pour les régénérer. Les mesures de lecture et les diagnostics figurent dans le [journal de développement du DVC](experiments/dvc/README.md).

## Crédits et licences

**Retr0Spect2** a créé ce port avec **Codex**, qui l’a assisté dans le développement, les essais sur Pocket et la préparation des releases.

Le port utilise les sources de [CD-i MiSTer](https://github.com/MiSTer-devel/CDi_MiSTer/tree/56857f5a20f3acc73ee18066319fe7ad418f9905) et le [modèle openFPGA d’Analogue](https://github.com/open-fpga/core-template). Les licences des composants CD-i figurent dans [le cœur Mono I](src/fpga/cdi/LICENSE) et [les sources MPEG](src/rtl/LICENSE). Le contrôleur PSRAM d’Adam Gastineau conserve sa [notice MIT](src/fpga/core/psram.sv).

Le démarrage direct utilise le module OS-9 `playcdi` de CD-i Fan, distribué sous licence LGPL 2.0 ou ultérieure. [Source de playcdi](https://github.com/MiSTer-devel/CDi_MiSTer/blob/56857f5a20f3acc73ee18066319fe7ad418f9905/mem/playcdi.s)

