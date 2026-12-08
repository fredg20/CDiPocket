# Philips CDi pour Analogue Pocket

Cœur openFPGA du lecteur **Philips CD-i Mono I**, adapté de CD-i MiSTer par **Retr0Spect2**. La version **0.5.3** ouvre le sélecteur de disques au lancement et prend en charge les images ISO brutes via leur CUE. [Notes de la version 0.5.3](dist/RELEASE-0.5.3.md) · [Releases GitHub](https://github.com/fredg20/CDiPocket/releases)

## Installation

1. Utiliser une Analogue Pocket équipée d’Analogue OS **2.3 ou plus récent**.
2. Extraire `CDiPocket-0.5.3.zip` à la racine de la microSD. Le cœur s’installe dans `Cores/Retr0Spect2.CDi` et apparaît sous **Philips CDi** dans openFPGA. Pour construire un paquet localement, suivre la section [Compilation](#compilation).
3. Placer les images de disques dans `Assets/cdi/common/`, puis lancer **CDi** dans **Philips CDi**.

`CDiPocket-0.5.3.zip` installe les trois ROM dans `Assets/cdi/common/`. À partir de la **0.5.4-dev.2**, les trois ROM sont obligatoires au lancement, y compris pour les jeux qui fonctionnent sans la cartouche vidéo. Pour un paquet compilé localement, placer ses ROM dans ce même dossier avec les noms et tailles suivants.

| Fichier | Taille | Rôle |
| --- | ---: | --- |
| `boot0.rom` | 512 Kio | BIOS principal requis |
| `boot1.rom` | 8 Kio | Firmware SLAVE requis |
| `boot2.rom` | 128 Kio (131 072 octets) | Firmware de la cartouche vidéo DVC |

Si la ROM DVC attendue manque, choisir `boot2.rom` dans le sélecteur de fichiers `.rom` de la Pocket. Le lancement reprend avec le disque déjà sélectionné. Avec le BIOS CD-i 200, un CUE compatible et **Autoplay** activé, le jeu démarre directement. Le message `File ID [5] size bad` indique que la ROM DVC a une taille incorrecte. Vérifier que `Assets/cdi/common/boot2.rom` fait exactement 131 072 octets.

### Mise à jour depuis `Developer.CDi`

Sauvegarder `Saves/cdi/common/nvram.sav`. Après avoir installé le nouveau paquet, déplacer les réglages et préréglages à conserver de `Developer.CDi` vers `Retr0Spect2.CDi` dans `Settings/` et `Presets/`, puis retirer l’ancien dossier `Cores/Developer.CDi` de la microSD. Le cœur continue d’utiliser la même sauvegarde partagée.

## Disques et réglages

En **0.5.3**, sélectionner le disque à l’ouverture du cœur. Avec le BIOS CD-i 200, un jeu choisi par son CUE démarre directement. Pour un CDIP, utiliser le menu Philips une fois le disque chargé. En **0.5.2**, ouvrir le sélecteur de disques depuis **Core Settings → Load CD-i Disc**.

| Format de disque | Chargement |
| --- | --- |
| CUE monopiste avec BIN | Sélectionner le CUE avec une piste `CDI/2352` ou `MODE2/2352` et `INDEX 01 00:00:00`. Placer le BIN à côté du CUE. La 0.5.2 permet aussi de sélectionner directement le BIN brut. |
| CUE monopiste avec ISO brut | À partir de la 0.5.3, sélectionner le CUE qui référence l’ISO Mode 2 à secteurs de 2 352 octets. Garder les deux fichiers dans le même dossier. |
| CUE multipiste avec un seul BIN | Convertir le CUE en CDIP. La lecture directe est en développement pour la 0.5.4-dev.6. Le banc couvre un BIN brut de 2 352 octets par secteur avec des pistes `CDI/2352`, `MODE2/2352` et `AUDIO`, ainsi que les `INDEX 00`, `INDEX 01` et les préintervalles audio `PREGAP`. |
| CUE qui référence plusieurs fichiers | Convertir le CUE et les fichiers qu’il référence en CDIP, puis sélectionner le fichier `.cdip`. |
| CD-i Ready | Convertir le CUE avec tous ses BIN. Le convertisseur préserve le premier `INDEX 00`, remet en clair les secteurs Mode 2 brouillés du jeu et conserve la table des pistes audio. Conversion vérifiée sur *Accelerator (Europe)*. |

Dans le **Convertisseur CDIP** pour Windows, choisis le CUE, puis clique sur **Convertir**. Le CDIP est créé à côté du CUE par défaut. Tu peux choisir un autre emplacement, puis ouvrir son dossier depuis l’application. Pour lancer [l’interface depuis les sources](tools/cdip_converter.py), utilise Python 3.10 ou plus récent avec Tkinter.

```powershell
pythonw tools/cdip_converter.py
```

Le [convertisseur en ligne de commande](tools/cue_to_cdip.py) fonctionne aussi avec Python 3.10 ou plus récent.

```sh
python tools/cue_to_cdip.py "Mon disque.cue"
```

- **Controls** permet de réassigner **Button 1**, **Button 2** et **Buttons 1 + 2**. Les boutons par défaut sont A, B et X. La croix de direction commande le pointeur.
- **Video region** permet de choisir **PAL (50 Hz)** ou **NTSC (60 Hz)**. Le lecteur redémarre lors d’un changement de région. En **0.5.4-dev.4**, avec **Autoplay** coché, le cœur relance directement le jeu chargé depuis un CUE compatible dans la nouvelle région. Avec **Autoplay** décoché, le menu Philips s’ouvre avec le disque disponible.
- À partir de la **0.5.4-dev.3**, **Autoplay** est activé par défaut. Décoche cette option dans **Core Settings** pour ouvrir le menu Philips avec le CUE sélectionné et lancer le jeu via **Play CD-i**. Le choix est mémorisé après **Quit**.
- En **0.5.4-dev.5**, **Autoplay** lance aussi les CDIP dont le descripteur de volume déclare une application CD-i native ou CD Bridge. Ces titres redémarrent directement lors d’un changement de région. Les CD audio et les CDIP dont le titre n’est pas identifié passent par le lecteur Philips.
- Pour écrire la NVRAM sur la carte, enregistrer dans le jeu puis choisir **Quit** dans le menu Pocket.

Pour changer de disque pendant une partie, utiliser **Load CD-i Disc**. Le lecteur signale le retrait et l’insertion au programme en cours. Le remplacement conserve le réglage vidéo sélectionné.

## Essais sur la Pocket

- **0.5.4-dev.5**. *Accelerator (Europe)*, converti de CD-i Ready en CDIP, démarre directement en **PAL (50 Hz)** avec **Autoplay**. La première course se joue avec la musique.
- **0.5.3**. Le chargement CUE/ISO a été confirmé avec *Tetris (1992)(Philips)(EU-US)[!]* et un deuxième jeu sur le bitstream de la 0.5.3-dev.11 repris dans cette version.
- **0.5.3-dev.10**. Le CUE/BIN de *Tetris (USA, Europe)* a lancé le jeu directement en **NTSC (60 Hz)**.
- **0.5.2**. Les mires DVC NTSC et PAL atteignent leur fin normale avec une image et un son continus, y compris après un démarrage à froid en PAL. La lecture, le saut de piste et l’arrêt fonctionnent sur un CD audio et sur un disque mixte vidéo et CD audio au format CDIP. La sauvegarde de *Link – The Faces of Evil* se recharge après **Quit** et relance, ainsi qu’après le passage d’**Auto** à **PAL (50 Hz)**.
- **Prototype DVC 0.3.15**. Plusieurs scènes de *Space Ace* ont été vérifiées, y compris un nouvel essai après un échec.

## Compilation

Le projet [Quartus](src/fpga/ap_core.qpf) cible le Cyclone V de la Pocket. Utiliser **Quartus Prime Lite 25.1std** et Python 3.10 ou plus récent. Depuis la racine du projet, lancer Quartus sous PowerShell avec `quartus_sh` dans le `PATH`.

```powershell
Push-Location src/fpga
quartus_sh --flow compile ap_core
Pop-Location
```

Après une compilation réussie, créer le ZIP openFPGA avec la version déclarée dans `core.json`.

```powershell
$cdiVersion = (Get-Content core.json -Raw | ConvertFrom-Json).core.metadata.version
python experiments/dvc/package.py src "dist/CDiPocket-$cdiVersion-local.zip" --main
```

Le paquetage vérifie le placement et les marges TimeQuest avant de créer le ZIP openFPGA. L’archive `CDiPocket-0.5.3-sources.zip` contient les sources des firmwares MPEG et la procédure pour les régénérer. Les mesures de lecture et les diagnostics figurent dans le [journal de développement du DVC](experiments/dvc/README.md).

## Crédits et licences

**Retr0Spect2** a créé ce port avec **Codex**, qui l’a assisté dans le développement, les essais sur Pocket et la préparation des releases.

Le port utilise les sources de [CD-i MiSTer](https://github.com/MiSTer-devel/CDi_MiSTer/tree/56857f5a20f3acc73ee18066319fe7ad418f9905) et le [modèle openFPGA d’Analogue](https://github.com/open-fpga/core-template). Les licences des composants CD-i figurent dans [le cœur Mono I](src/fpga/cdi/LICENSE) et [les sources MPEG](src/rtl/LICENSE). Le contrôleur PSRAM d’Adam Gastineau conserve sa [notice MIT](src/fpga/core/psram.sv).

Le cœur intègre le module de démarrage OS-9 `playcdi` de CD-i Fan, distribué sous licence LGPL 2.0 ou ultérieure. [Source de playcdi](https://github.com/MiSTer-devel/CDi_MiSTer/blob/56857f5a20f3acc73ee18066319fe7ad418f9905/mem/playcdi.s)

