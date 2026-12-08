# Philips CDi pour Analogue Pocket

**Philips CDi** est un cœur openFPGA du lecteur **Philips CD-i Mono I**, adapté de CD-i MiSTer par **Retr0Spect2**. La version **1.0** prend en charge la cartouche vidéo numérique (DVC), les CD audio, le démarrage automatique des jeux compatibles et les sauvegardes par disque.

## Fichiers de la version 1.0

Le paquet d’installation est daté du **8 décembre 2026**. [Versions GitHub](https://github.com/fredg20/CDiPocket/releases)

| Fichier | Contenu |
| --- | --- |
| `Retr0Spect2.CDi_1.0_2026-12-08.zip` | Cœur openFPGA et trois ROM à installer sur la microSD |
| `CDiPocket-1.0-sources.zip` | Projet Quartus, sources des firmwares MPEG et du convertisseur CDIP, bancs de simulation et licences |
| `Convertisseur CDIP 1.0.0.exe` | Convertisseur autonome pour Windows |
| `SHA256SUMS.txt` | Empreintes des deux ZIP et du convertisseur |

## Installation

1. Utilise une Analogue Pocket équipée d’**Analogue OS 2.3** ou d’une version plus récente.
2. Extrais `Retr0Spect2.CDi_1.0_2026-12-08.zip` à la racine de la microSD. Le cœur s’installe dans `Cores/Retr0Spect2.CDi` et ses trois ROM dans `Assets/cdi/common/`.
3. Place tes images de disques dans `Assets/cdi/common/`, puis ouvre **openFPGA → Philips CDi → CDi**. Choisis le fichier `.cue` ou `.cdip` dans le sélecteur de disques.

Les trois ROM sont requises au lancement, y compris pour les jeux qui fonctionnent sans la cartouche vidéo. Pour un paquet compilé localement, place-les dans `Assets/cdi/common/`.

| Fichier | Taille | Rôle |
| --- | ---: | --- |
| `boot0.rom` | 512 Kio | BIOS principal |
| `boot1.rom` | 8 Kio | Firmware SLAVE |
| `boot2.rom` | 128 Kio | Firmware de la cartouche vidéo DVC |

Si la Pocket demande un fichier `.rom` après la sélection du disque, choisis `boot2.rom` pour reprendre le lancement. Si elle affiche `File ID [5] size bad`, vérifie que ce fichier fait exactement **131 072 octets**.

### Mise à jour depuis une ancienne version

Sauvegarde `Saves/cdi/common/` avant l’installation. Si ta version utilisait `nvram.sav`, consulte la [procédure de reprise](#sauvegardes-par-disque). Les fichiers `.nvr` déjà créés avec **CDiPerDisc** sont repris directement par **CDi**. Pour libérer la place occupée par le profil d’essai, retire `Cores/Retr0Spect2.CDiPerDisc` après avoir vérifié le chargement dans le cœur principal.

Si tu viens de `Developer.CDi`, déplace les réglages et préréglages à conserver de `Developer.CDi` vers `Retr0Spect2.CDi` dans `Settings/` et `Presets/`, puis retire `Cores/Developer.CDi` de la microSD.

## Disques et réglages

| Format de disque | Chargement |
| --- | --- |
| CUE monopiste avec BIN ou ISO brut | Sélectionne le CUE. Il doit référencer une image à secteurs de 2 352 octets et déclarer une piste `CDI/2352` ou `MODE2/2352`. Place l’image à côté du CUE. |
| CUE multipiste avec un seul BIN | Sélectionne le CUE et conserve son BIN brut dans le même dossier. Les pistes `CDI/2352`, `MODE2/2352` et `AUDIO` peuvent partager le fichier. Le cœur prend en compte les `INDEX 00`, `INDEX 01` et les préintervalles audio `PREGAP`. |
| CDIP | Sélectionne directement le `.cdip`. Ce format prend en charge les titres CD-i, les disques mixtes et les CD audio. |
| CUE qui référence plusieurs BIN | **Conversion en CDIP obligatoire.** Garde le CUE et ses BIN ensemble, puis convertis le CUE. |
| CD-i Ready | **Conversion en CDIP obligatoire.** Le convertisseur préserve les données de jeu du premier `INDEX 00` et la table des pistes audio. |

### Convertisseur CDIP

Sous Windows, lance **`Convertisseur CDIP 1.0.0.exe`**, fourni séparément avec la version 1.0. Choisis le CUE, puis clique sur **Convertir**. Le CDIP est créé à côté du CUE par défaut. Choisis ensuite ce CDIP sur la Pocket.

Pour lancer le convertisseur depuis les sources, utilise Python **3.10 ou plus récent**. L’interface graphique utilise Tkinter.

```powershell
pythonw tools/cdip_converter.py
python tools/cue_to_cdip.py "Mon disque.cue"
```

### Core Settings

- **Autoplay** est coché par défaut. Avec le BIOS CD-i 200, les jeux compatibles se lancent directement depuis leur CUE ou CDIP. Les CD audio s’ouvrent dans le lecteur Philips. Décoche **Autoplay** pour choisir **Play CD-i** au menu Philips. Le réglage est mémorisé après **Quit**.
- **Video region** permet de choisir **PAL (50 Hz)** ou **NTSC (60 Hz)**. Le changement de région redémarre le lecteur. Avec **Autoplay** coché, le cœur relance le jeu compatible déjà chargé.
- **Controls** permet de réassigner **Button 1**, **Button 2** et **Buttons 1 + 2**, associés par défaut à A, B et X. La croix commande le pointeur. Sur le Dock, le stick gauche d’une manette compatible commande aussi le pointeur.
- **Load CD-i Disc** remplace le disque pendant la partie. Le lecteur signale le retrait et l’insertion au programme en cours et conserve la région sélectionnée.

## Sauvegardes par disque

Enregistre la partie dans le jeu, puis choisis **Quit** dans le menu Pocket. Le cœur écrit un fichier `.nvr` de **8 192 octets** qui reprend le nom et le sous-dossier du CUE ou du CDIP choisi au lancement. Par exemple, la sauvegarde de `Assets/cdi/common/Tetris/Tetris.cue` se trouve dans `Saves/cdi/common/Tetris/Tetris.nvr`.

Avec **Load CD-i Disc**, la session conserve la sauvegarde du disque de lancement. Fais **Quit** avant de lancer un autre jeu avec sa propre sauvegarde.

Pour reprendre une partie issue de l’ancienne mémoire partagée, garde `Saves/cdi/common/nvram.sav` comme copie d’origine et copie ses 8 Kio vers le chemin `.nvr` du jeu. Si un `.nvr` existe déjà, conserve une copie des deux fichiers avant de choisir celui à charger.

### Échanger une sauvegarde avec MiSTer ou MAME

Les trois systèmes utilisent une NVRAM brute de **8 192 octets**. Copie le fichier sous le nom attendu par le système de destination, avec le cœur ou l’émulateur fermé et après avoir sauvegardé son fichier existant.

| Destination | Nom et emplacement |
| --- | --- |
| **Pocket · CDi 1.0** | `Saves/cdi/common/Mon jeu.nvr` pour `Assets/cdi/common/Mon jeu.cue`. Reproduis les sous-dossiers du disque. |
| **MiSTer · CD-i** | Fichier associé à l’image dans le dossier des sauvegardes de MiSTer, par exemple `Mon jeu.cue.sav`. Ouvre le menu OSD après avoir enregistré dans le jeu. |
| **MAME · cdimono1** | `nvram/cdimono1/mk48t08` dans le répertoire NVRAM de MAME. Quitte l’émulateur pour écrire ce fichier partagé. |

L’aller-retour Pocket–MAME a été vérifié en jeu avec les scores de Tetris. La compatibilité du format MiSTer a été vérifiée en simulation. [Stockage NVRAM MiSTer](https://github.com/MiSTer-devel/CDi_MiSTer/blob/main/README.md#nvram-storage) · [Puce Timekeeper dans MAME](https://github.com/mamedev/mame/blob/master/src/devices/machine/timekpr.cpp#L445)

### Si un disque ne se charge pas

Ouvre **Core Settings → Disc status** et lis le statut sélectionné. L’entrée est accessible pour tous les statuts, y compris **No error**. L’accessibilité est définie dans le manifeste openFPGA, tandis que le cœur actualise la valeur affichée. [Documentation Analogue](https://www.analogue.co/developer/docs/openfpga/core-definition-files/interact-json)

| Statut | Action |
| --- | --- |
| **No error** | Le cœur ne signale aucun problème de lecture ou de chargement. |
| **BIN or ISO missing** | Place l’image référencée par la ligne `FILE` à côté du CUE et vérifie son nom. |
| **Invalid CUE** | Vérifie les lignes `FILE`, `TRACK` et `INDEX` et la position des pistes dans l’image. |
| **Unsupported format** | Vérifie le format. Utilise le convertisseur pour les CD-i Ready et les CUE à plusieurs BIN. |
| **Disc read error** | Recharge le disque. Si l’erreur revient, recopie l’image sur la microSD et réessaie. |

Un chargement réussi via **Load CD-i Disc** ramène le statut à **No error**.

## Validation sur la Pocket

La version 1.0 utilise le bitstream validé dans le cœur principal **CDi 0.5.4-dev.10**. Les essais de développement sur Pocket ont couvert les fonctions suivantes.

- Démarrage des CUE/BIN et CUE/ISO, lecture des CUE à BIN unique multipistes et des CD audio et échange de CDIP.
- Lecture vidéo et audio des mires DVC jusqu’à leur fin en PAL et NTSC et jeu sur plusieurs scènes de *Space Ace*. Démarrage d’*Accelerator (Europe)* après conversion CD-i Ready.
- Passage progressif–entrelacé en mode portable et sur le Dock, ainsi que contrôle du pointeur au stick sur le Dock.
- Reprise d’une sauvegarde par disque de Tetris et écriture du fichier du disque de lancement après un échange.

## Compilation

Le projet [Quartus](src/fpga/ap_core.qpf) cible le Cyclone V de la Pocket. Utilise **Quartus Prime Lite 25.1std** et Python **3.10 ou plus récent**. Le nom du ZIP d’installation suit le format `<AuthorName>.<CoreName>_<Version>_<ReleaseDate>.zip`. Les commandes utilisent les valeurs du fichier `core.json`. Exécute-les depuis la racine des sources avec `quartus_sh` dans le `PATH`. [Nomenclature Analogue](https://www.analogue.co/developer/docs/openfpga/packaging-a-core)

```powershell
Push-Location src/fpga
quartus_sh --flow compile ap_core
Pop-Location
$cdiMetadata = (Get-Content core.json -Raw | ConvertFrom-Json).core.metadata
$cdiArchive = '{0}.{1}_{2}_{3}.zip' -f $cdiMetadata.author, $cdiMetadata.shortname, $cdiMetadata.version, $cdiMetadata.date_release
New-Item -ItemType Directory -Path output -Force | Out-Null
python experiments/dvc/package.py src "output/$cdiArchive" --main --rom-dir 'C:\chemin\vers\les-ROM'
```

Le paquetage vérifie le placement et les marges TimeQuest. Le dossier passé à `--rom-dir` contient les trois fichiers `boot0.rom`, `boot1.rom` et `boot2.rom`. Les fichiers `.mem` nécessaires à Quartus sont fournis. L’archive des sources contient aussi les instructions pour régénérer les firmwares MPEG. [Journal de développement du DVC](experiments/dvc/README.md)

## Crédits et licences

**Retr0Spect2** a créé ce port avec **Codex**, qui l’a assisté dans le développement, les essais sur Pocket et la préparation des versions.

Le port utilise les sources de [CD-i MiSTer](https://github.com/MiSTer-devel/CDi_MiSTer/tree/56857f5a20f3acc73ee18066319fe7ad418f9905) et le [modèle openFPGA d’Analogue](https://github.com/open-fpga/core-template). Les licences des composants CD-i figurent dans [le cœur Mono I](src/fpga/cdi/LICENSE) et [les sources MPEG](src/rtl/LICENSE). Le contrôleur PSRAM d’Adam Gastineau conserve sa [notice MIT](src/fpga/core/psram.sv).

Le cœur intègre le module de démarrage OS-9 `playcdi` de CD-i Fan, distribué sous licence LGPL 2.0 ou ultérieure. [Source de playcdi](https://github.com/MiSTer-devel/CDi_MiSTer/blob/56857f5a20f3acc73ee18066319fe7ad418f9905/mem/playcdi.s)
