# Philips CDi 1.0 pour Analogue Pocket

Cœur openFPGA du lecteur Philips CD-i Mono I avec prise en charge de la cartouche vidéo numérique (DVC), des CD audio et des sauvegardes par disque.

## Fichiers de la version 1.0

Le nom du ZIP d’installation reprend l’auteur, le nom du cœur, la version et la date de sortie.

| Fichier | Usage |
| --- | --- |
| [Retr0Spect2.CDi_1.0_2026-12-08.zip](Retr0Spect2.CDi_1.0_2026-12-08.zip) | Installer le cœur et les trois ROM sur la microSD |
| [CDiPocket-1.0-sources.zip](CDiPocket-1.0-sources.zip) | Consulter les sources et le guide de compilation |
| [Convertisseur CDIP 1.0.0.exe](<Convertisseur CDIP 1.0.0.exe>) | Convertir les disques sous Windows |
| [SHA256SUMS.txt](SHA256SUMS.txt) | Vérifier les fichiers téléchargés |

## Installation

1. Utilise une Analogue Pocket équipée d’**Analogue OS 2.3** ou d’une version plus récente.
2. Extrais `Retr0Spect2.CDi_1.0_2026-12-08.zip` à la racine de la microSD. L’archive installe **CDi** dans `Cores/Retr0Spect2.CDi` et les trois ROM requises dans `Assets/cdi/common/`.
3. Place tes disques dans `Assets/cdi/common/`, puis lance **openFPGA → Philips CDi → CDi**. Choisis le fichier `.cue` ou `.cdip` dans le sélecteur.

## Disques et options

| Format | Fichier à sélectionner |
| --- | --- |
| CUE monopiste avec BIN ou ISO brut à secteurs de 2 352 octets | Le `.cue`, avec l’image dans le même dossier |
| CUE multipiste avec un BIN unique | Le `.cue`, avec son BIN dans le même dossier |
| CDIP | Le `.cdip` |
| CD-i Ready ou CUE à plusieurs BIN | Le `.cdip` produit par le Convertisseur CDIP |

Sous Windows, lance `Convertisseur CDIP 1.0.0.exe`, choisis ton CUE et clique sur **Convertir**. Pour lancer le convertisseur depuis l’archive des sources, utilise `pythonw tools/cdip_converter.py` avec Python 3.10 ou plus récent et Tkinter.

Dans **Core Settings**, **Autoplay** lance les jeux compatibles, **Video region** sélectionne PAL ou NTSC et **Load CD-i Disc** permet de changer de disque en cours de partie. Les CD audio s’ouvrent dans le lecteur Philips. En cas de problème de chargement, consulte **Disc status**.

## Sauvegardes et mise à jour

Enregistre dans le jeu, puis choisis **Quit** dans le menu Pocket. Le fichier `.nvr` de 8 Kio prend le nom du disque de lancement et se trouve dans `Saves/cdi/common/`, avec les mêmes sous-dossiers que le disque. Un échange de disque conserve la sauvegarde de la session.

Avant une mise à jour, sauvegarde `Saves/cdi/common/`. **CDi 1.0** reprend directement les fichiers `.nvr` créés avec **CDiPerDisc**. Pour récupérer une partie de l’ancienne version, copie `nvram.sav` sous le nom `.nvr` attendu par le jeu. Par exemple, pour `Assets/cdi/common/Tetris/Tetris.cue`, utilise `Saves/cdi/common/Tetris/Tetris.nvr`. Garde une copie des fichiers existants avant tout remplacement.

Les sauvegardes `.nvr` sont des fichiers bruts de 8 192 octets. Pour les échanger avec MAME ou MiSTer, copie le fichier sous le nom attendu par la destination. Le format a été vérifié en simulation avec MiSTer et en jeu avec MAME et Tetris.

## Crédits

Port de **Retr0Spect2**, créé avec l’assistance de **Codex**, à partir de CD-i MiSTer et du modèle openFPGA d’Analogue. Les sources, les licences et le guide de compilation accompagnent cette version.
