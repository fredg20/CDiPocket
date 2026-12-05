# Prototype DVC

Cette version d’essai utilise un seul processeur de macroblocs, une horloge VMPEG à 60 MHz et la PSRAM de la Pocket pour les images décodées. Le paquetage installe le prototype de lecture sous `Retr0Spect2.CDiDVC` et la trace CDIC sous `Retr0Spect2.CDiDVCCmd`.

## Reconstruction

Préparer un nouveau dossier avec Python 3, le dépôt de référence `CDI_MiSTer` au commit `56857f5a20f3acc73ee18066319fe7ad418f9905` et le répertoire `bin` de xPack GNU RISC-V Embedded GCC 15.2.0-1. À partir de la racine de ce dépôt, utiliser la commande PowerShell suivante avec les chemins locaux.

```powershell
python experiments/dvc/prepare.py ../CDI_MiSTer 'C:\outils\riscv\bin' ../cdi-dvc-build --trace
Push-Location ../cdi-dvc-build/fpga
& 'C:\altera_lite\25.1std\quartus\bin64\quartus_sh.exe' --flow compile ap_core
Pop-Location
python experiments/dvc/package.py ../cdi-dvc-build ../CDiPocket-DVC-trace.zip --trace
```

Omettre `--trace` pour reconstruire le prototype de lecture, ou utiliser `--hardware-reconstruction` pour le diagnostic 0.3.7. Les correctifs expérimentaux s’appliquent aux sources CDiPocket du commit `c04ea0a`, que le script extrait de l’historique. Le dossier de compilation est séparé du dépôt de référence. Les micrologiciels des processeurs MPEG sont compilés à partir des sources MiSTer. Le contrôleur PSRAM d’Adam Gastineau conserve sa licence MIT dans `psram.sv`. [Source du contrôleur PSRAM](https://github.com/agg23/analogue-pocket-utils/blob/78482d1b363606336f4535aa0adc2e957bc20558/ip/mem/psram.sv)

Pour le test actuel, les ZIP et les projets Quartus compilés se trouvent sous `.quartus-dvc-study` dans l’espace de travail. Le prototype utilise `boot0.rom`, `boot1.rom` et `boot2.rom` dans `Assets/cdi/common` et une NVRAM volatile.

## Point de reprise

Sur la mire NTSC sans liste de lecture, la trace mesure le temps en millisecondes à partir du lancement de la lecture VMPEG. La Pocket a affiché `PIC 002B`, `STP 070E`, `OFF 0741` et `MIS 07C8`. La première image apparaît à 43 ms, le CDIC demande de stopper la livraison des secteurs à 1 806 ms et le VMPEG s’arrête à 1 857 ms. Le premier secteur en retard arrive à 1 992 ms. Les indicateurs d’erreur de lecture hôte, de manque de données audio et vidéo et de fin MPEG restent vides.

La trace CDIC fige les registres au premier `STP`. Sur la mire NTSC, `STP 0714` précède `OFF 0741`, puis `MIS 07A6`. Sur *Space Ace* (USA), `STP 0691` précède `OFF 0696`. Dans les deux essais, le pilote écrit `DBF 0000` (`WHY DB14`) pendant une lecture Mode 2 (`RUN 002A`). `CMD 002E` est la valeur du registre et le bit de lancement de commande de DBUF est à zéro. Les derniers secteurs acceptés, à 00:17:67 et à 01:36:10 respectivement, correspondent à des secteurs vidéo ordinaires dans les images d’origine.

La variante « CD-i DVC trace PC » ajoute l’adresse de l’instruction qui écrit dans DBUF. Les valeurs du tableau sont en hexadécimal.

| Champ | Signification |
| --- | --- |
| `WHY` | Arrêt déclenché par `0023`, `0024` ou par une écriture avec le bit 14 de DBUF à zéro (`DB14`) |
| `CMD`, `DBF`, `RUN` | Registre de commande, dernière valeur écrite dans DBUF et dernière commande de lecture ou de recherche exécutée |
| `TMS`, `TFR` | Registre TIME, avec minutes et secondes dans le premier mot, trame et indicateurs dans le second |
| `SMS`, `SFM` | Dernier secteur accepté, avec minutes et secondes dans le premier mot, trame et sous-mode dans le second |
| `PCH`, `PCL` | Adresse de l’instruction 68070 qui a écrit dans DBUF, en deux mots de 16 bits |

Dans *Space Ace* et sur la mire NTSC, la version 0.2.1 relève `PCH 0042` et `PCL ACE8`. Dans le BIOS CD-i 200, `0042ACE8` efface le bit 14 de DBUF dans la routine de clôture d’une requête. La routine traite aussi le statut associé et signale l’appelant. La [capture Space Ace](/J:/Memories/Screenshots/20261204_084916.png) montre les registres et le compteur ordinal.

La version 0.2.2 « CD-i DVC driver trace » ajoute les valeurs suivantes au premier arrêt de la lecture.

| Champ | Valeur relevée |
| --- | --- |
| `CLH`, `CLL` | Adresse de l’appel à `0042ACA8`, en deux mots de 16 bits |
| `STA` | Mot d’état lu à `0042ACFA` pendant la clôture |
| `END` | Mot bas de l’adresse de l’instruction qui mène à la branche de clôture `0042A528` |
| `INI` | État de la requête au début du test de clôture |
| `CNT` | Mot bas du compteur restant avant le test de clôture |

La version 0.2.2 relève `CLH 0042`, `CLL A492`, `STA 00F4`, `END A4F2` et `INI 0040` sur les deux disques. Le traitement de l’interruption Mode 2 clôt la requête après avoir détecté que son état a quitté `0020`. Dans les deux essais, `CNT` reste vide puisque le branchement précède la lecture du compteur. Le code OS-9 `E$Read` (`00F4`) est déjà présent lorsque le pilote clôt la requête. La trace hôte ne signale aucune erreur de transfert et le VMPEG s’arrête après le CDIC. Le site d’écriture du statut reste à déterminer. [Capture Space Ace](/J:/Memories/Screenshots/20261204_091151.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_091230.png) · [Liste des codes OS-9](https://www.icdia.co.uk/microware/tech/tech_error.pdf#page=8)

La version 0.2.3 « CD-i DVC status trace » compare l’adresse et la valeur de la dernière écriture du statut avec celles que le pilote relit à la clôture. `WRP` donne le mot bas de l’adresse de l’instruction dans le BIOS CD-i 200, dont le mot haut vaut `0042`. `WRV` donne le statut écrit. Les deux champs suivants dépendent de l’instruction.

| `WRP` | `ARG` | `AUX` |
| --- | --- | --- |
| `A60C` | Octet `PCL_Ctrl` du descripteur de tampon | Mot bas de l’adresse de cet octet |
| `A64A` | Registre DBUF mémorisé par l’interruption | Instruction précédant l’entrée dans `0042A644` |
| `AA46` | Octets de statut et d’erreur du canal DMA CDIC | Instruction précédant l’entrée dans `0042AA40` |

Le bit 0 de `PCL_Ctrl` indique un tampon plein. Le CD-RTOS interrompt la lecture s’il doit réutiliser un tampon encore marqué plein. [Spécification CD-i, chapitre VII](https://www.icdia.co.uk/docs/GRNBK/BY_NAME/rtos)

Les deux captures donnent `WRP A60C`, `WRV 00F4` et `ARG 0001`. À `0042A5F4`, `cdapdriv` teste le bit 0 du descripteur `PCL_Ctrl`. Le bit est actif, donc le pilote passe la requête en état `0040` et écrit `E$Read` à `0042A60C`. Le descripteur a pour adresse basse `BF48` dans *Space Ace* et `1350` sur la mire. [Capture Space Ace](/J:/Memories/Screenshots/20261204_093245.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_093331.png)

Dans `fmvdrv` de la ROM DVC utilisée, `00E54710` remet le compteur d’octets du descripteur à zéro et `00E54714` efface `PCL_Ctrl`. La cadence de libération des descripteurs par le pilote vidéo reste à comparer à la cadence à laquelle `cdapdriv` tente de les réutiliser.

### Suivi des tampons de lecture

« CD-i DVC buffer trace » 0.2.4 observait le remplissage par `0042A56A` et les écritures CPU qui effaçaient le bit « plein » des descripteurs suivis. Il figeait l’historique du tampon que `0042A5F4` trouve plein lorsque `0042A60C` écrit `00F4`.

| Champ | Valeur relevée |
| --- | --- |
| `BN`, `ADR` | Adresse complète du descripteur `PCL_Ctrl` |
| `FUL`, `REL` | Âge du dernier remplissage et de la dernière libération au moment du dépassement, en millisecondes |
| `CNT` | Nombre de libérations observées pour ce descripteur |
| `RPH`, `RPL` | Adresse de l’instruction qui a effectué sa dernière libération |
| `WRT` | Nombre global de remplissages observés |
| `VFR`, `AFR` | Nombre global de libérations observées aux instructions repérées dans `fmvdrv` et `madriv` |

Les valeurs sont en hexadécimal. Les âges utilisent un compteur modulo 65 536 ms. Un tiret indique une valeur absente du relevé. Deux descripteurs dont les adresses diffèrent d’un multiple de 2 048 octets partagent une entrée de l’historique. La trace vérifie l’adresse complète avant de présenter les données de cette entrée.

| Essai | Descripteur | Temps plein avant l’arrêt | Libérations observées pour ce tampon | Libérations vidéo et audio observées |
| --- | --- | ---: | ---: | ---: |
| *Space Ace* | `00DFBF48` | 1 239 ms | 0 | 48 vidéo et 21 audio |
| Mire linéaire NTSC | `00D01350` | 1 185 ms | 0 | 67 vidéo et 24 audio |

Dans les deux essais, d’autres tampons ont été libérés alors que le CDIC a retrouvé le descripteur fautif encore plein. Dans `fmvdrv`, `00E5329A` consulte le bit 13 de `E0405E` avant de transférer un paquet. L’implémentation VMPEG de MiSTer déduit ce bit de l’état de la FIFO vidéo. Cette lecture et le descripteur sélectionné par le pilote permettraient de situer le délai de recyclage. [Capture Space Ace](/J:/Memories/Screenshots/20261204_100704.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_100732.png)

### Calcul du niveau de la FIFO vidéo

Le prototype 0.1.1 interprète la différence des pointeurs comme une distance signée sur 29 bits. Quand le pointeur d’écriture synchronisé prend du retard sur la lecture, une distance négative indique un manque de données. Une distance positive supérieure à 62 000 octets signale la saturation au pilote via `E0405E`. La simulation couvre l’avance du lecteur, la limite de saturation et le retour à zéro des pointeurs dans les deux sens. La version se reconstruit sans option de trace.

Avec le prototype 0.1.1, la mire linéaire NTSC coupe encore avant 30 secondes et redémarre en boucle. *Space Ace* affiche de nouveau son message d’erreur.

La version « CD-i DVC FIFO trace » 0.2.5 conservait `ADR`, `BN` et `FUL` et ajoutait les observations suivantes.

| Champ | Valeur relevée |
| --- | --- |
| `SB`, `SEL` | Adresse du dernier descripteur consulté par `fmvdrv` à `00E53BEC` |
| `VIS` | Consultations du descripteur fautif depuis son dernier remplissage |
| `REG` | Dernière valeur lue dans `E0405E` par l’instruction `00E5329A` |
| `RDY`, `BSY` | Nombre de lectures avec le bit 13 actif et inactif respectivement |
| `BMS` | Plus long intervalle entre une lecture occupée et une lecture disponible ou l’arrêt, en millisecondes |

Sur les deux disques, `SEL/SB` concordent avec `ADR/BN`. `VIS` relève respectivement 103 et 86 consultations du tampon bloqué. À l’arrêt, le pilote lit `REG 0000`. Le premier refus sans lecture disponible suivante remonte à 1 037 ms dans *Space Ace* (`BMS 040D`) et à 867 ms sur la mire (`BMS 0363`). [Capture Space Ace](/J:/Memories/Screenshots/20261204_110918.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_110951.png)

La version « CD-i DVC decoder trace » 0.2.6 conserve les informations sur le descripteur et le registre `E0405E`, et fige un échantillon dans le domaine d’horloge du décodeur quand `0042A60C` écrit `00F4`.

| Champ | Valeur relevée |
| --- | --- |
| `RDH`, `RDL` | Pointeur de lecture de la FIFO vidéo, en octets |
| `WRH`, `WRL` | Pointeur d’écriture synchronisé de la FIFO vidéo, en octets |
| `DPC` | Mot bas de l’adresse de lecture des instructions du processeur MPEG |
| `DST` | Octet haut pour le nombre d’images décodées en attente, octet bas pour l’état du micrologiciel |

La 0.2.6 mesure 23 195 octets restants dans la FIFO de *Space Ace* (`WR 0001A09B`, `RD 00014600`) et 14 042 sur la mire (`WR 0002513D`, `RD 00021A63`) au moment de `E$Read`. Les deux niveaux sont sous le seuil de 62 000 octets. `REG 0000` correspond à la dernière lecture du pilote et `BMS` mesure le temps écoulé sans lecture disponible. Ces champs ne mesurent pas un état continuellement saturé. [Capture Space Ace](/J:/Memories/Screenshots/20261204_112811.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_112840.png)

Dans les deux essais, la file des images décodées est vide. Le dernier accès aux instructions du processeur MPEG (`0820` et `0814`) tombe dans `plm_video_process_macroblock`, au voisinage de l’attente d’un descripteur de commande libre. Le relevé désigne deux points à examiner dans le chemin de reprise. Le pilote `fmvdrv` peut quitter le traitement avant `00E5329A` selon son état et l’horodatage des paquets. Le processeur de macroblocs peut pendant ce temps limiter la vitesse à laquelle le décodeur libère la FIFO. Aucun correctif de reprise n’a encore été validé sur la Pocket.

La version « CD-i DVC resume trace » 0.2.7 observe le délai entre le retour de la disponibilité matérielle après un refus et la prochaine lecture disponible par `fmvdrv`. Si le pilote clôt la requête pendant ce délai, la trace fige les champs suivants.

| Champ | Valeur relevée |
| --- | --- |
| `MSK` | Dernier masque d’interruptions FMV écrit dans `E04060` |
| `IRQ` | Dernière valeur du statut d’interruptions lue à `00E52E42` depuis le retour de la disponibilité |
| `TIM` | Nombre de lectures du statut avec le bit 8 actif depuis le retour de la disponibilité |
| `RTN`, `LST` | Nombre de retours par `00E53312` et mot bas de l’instruction qui précède le dernier retour |
| `GAP` | Durée entre le retour de la disponibilité matérielle et l’écriture de `E$Read`, en millisecondes |

| Essai | `GAP` | Lectures avec le bit du temporisateur actif | Retours par `00E53312` | Dernière branche |
| --- | ---: | ---: | ---: | --- |
| *Space Ace* | 1 017 ms | 102 | 108 | `00E5327C` |
| Mire linéaire NTSC | 818 ms | 82 | 92 | `00E5327C` |

Pendant ces intervalles, le temporisateur continue de réveiller `fmvdrv` à environ 100 Hz. Dans les deux cas, le dernier retour par `00E5327C` arrive après que le calcul à `00E53224` a retenu zéro octet à transférer. Ce calcul compare le SCR du paquet, corrigé par le pilote, à son horloge `V_SCR`. Le retour précède la relecture de `E0405E`. Le signe et la valeur de l’écart restent à relever pour déterminer de quel côté de la fenêtre le paquet a été écarté. [Capture Space Ace](/J:/Memories/Screenshots/20261204_115637.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_115704.png)

La version « CD-i DVC timestamp trace » 0.2.8 lit directement `D0` et `D4` dans le 68070. À `00E53238`, `D0` contient le SCR ajusté par le pilote, avec 300 unités retranchées, et `D4` vaut `D0 - V_SCR`. Les deux registres restent stables sur la branche vers `00E53266`. La trace retient le premier contrôle après le retour de la disponibilité, puis le dernier paquet dont le rejet conduit au retour `00E5327C`.

| Champs | Valeur relevée |
| --- | --- |
| `FDH/FDL`, `LDH/LDL` | Valeurs signées de `D4` au premier contrôle et au dernier rejet |
| `FSH/FSL`, `LSH/LSL` | SCR ajustés dans `D0` aux mêmes instants |
| `FTM`, `LTM` | Millisecondes depuis le retour de la disponibilité au premier contrôle et au dernier retour sur rejet |

La fenêtre d’acceptation de `D4` va de −5 000 à +300 unités de l’horloge `V_SCR` à 22,5 kHz. `V_SCR` se déduit des relevés en calculant `D0 - D4`.

| Essai | `D0` aux deux relevés | Premier `D4` | Dernier `D4` | Intervalle | Progression de `V_SCR` |
| --- | ---: | ---: | ---: | ---: | ---: |
| *Space Ace* | 8 401 | −5 382 | −28 007 | 1 005 ms | 22 625 unités |
| Mire linéaire NTSC | 25 894 | −5 019 | −24 044 | 845 ms | 19 025 unités |

Le pilote reteste le même SCR pendant que `V_SCR` avance à environ 22,5 kHz, dans la résolution d’une milliseconde du relevé. Le paquet est déjà hors fenêtre au premier contrôle, à 239 ms de retard dans *Space Ace* et à 223 ms sur la mire, pour une limite d’environ 222 ms sur l’écart ajusté. Les SCR bruts des secteurs `01:34:68` et `00:16:53` valent respectivement 34 804 et 104 776 unités à 90 kHz, ce qui donne exactement les deux `D0` relevés après conversion et soustraction des 300 unités. [Capture Space Ace](/J:/Memories/Screenshots/20261204_112455.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_112535.png)

### Profil du processeur de macroblocs et de la PSRAM

La version « CD-i DVC worker profile » 0.2.9 se reconstruit avec `--trace-buffers` dans les deux commandes Python. Le profil commence au démarrage de la lecture VMPEG et se termine au dernier passage de la FIFO vidéo de pleine à disponible avant `E$Read`. Ce point de mesure exclut les tentatives sur le paquet déjà hors délai. L’état du micrologiciel `WST` est relevé lors de `E$Read`.

| Champ | Valeur relevée |
| --- | --- |
| `ELP` | Durée de la fenêtre de mesure |
| `WAC` | Temps passé dans la reconstruction ou la compensation de mouvement, accès mémoire compris |
| `WMR`, `WMW` | Temps avec une demande de lecture ou d’écriture du processeur en cours, arbitrage compris |
| `MBY`, `PBY` | Temps d’occupation du pont 64→16 bits et du contrôleur PSRAM, y compris les accès de l’affichage |
| `PRD`, `PWR` | Nombre de blocs de 256 transactions PSRAM de 16 bits émises en lecture ou en écriture |
| `FRM` | Nombre d’images remises à la file d’affichage |
| `WST` | Dernier état publié par le micrologiciel du processeur de macroblocs |

Les compteurs de temps sont affichés en blocs de 4 096 cycles à 60 MHz, soit environ 68,27 µs par unité. Les compteurs de transactions représentent 512 octets adressés par unité. Les valeurs sont en hexadécimal.

| Essai | Fenêtre | `WAC` | Lecture en cours | Écriture en cours | Pont occupé | Contrôleur PSRAM occupé | Débit PSRAM | Images remises |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| *Space Ace* | 774 ms | 65,1 % | 38,2 % | 29,4 % | 74,4 % | 55,8 % | 11,2 Mo/s | 5 |
| Mire linéaire NTSC | 961 ms | 70,7 % | 40,7 % | 33,8 % | 81,1 % | 60,8 % | 12,2 Mo/s | 11 |

Les deux relevés montrent environ huit cycles du pont par transaction de 16 bits et six cycles d’occupation du contrôleur PSRAM. Les lectures représentent 88 % des transactions. Les demandes en cours incluent le temps d’arbitrage et peuvent coïncider avec l’exécution d’instructions du processeur. `WAC` couvre deux états publiés par le micrologiciel et ne sert pas de dénominateur à ces mesures. À `E$Read`, les deux essais relèvent `WST = 0022`, l’état 34 de la compensation de mouvement. La mire enregistre `MIS` à 1 994 ms, après l’arrêt CDIC à 1 808 ms et la désactivation VMPEG à 1 855 ms. [Capture Space Ace](/J:/Memories/Screenshots/20261204_114854.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_114921.png)

Ces mesures désignent le chemin d’accès aux images comme une limite importante du débit MPEG. Le pont de la 0.2.9 sérialise chaque mot de 64 bits en quatre transactions PSRAM de 16 bits sur `cram0`.

### Variante à deux ports PSRAM

La version « CD-i DVC dual PSRAM » 0.3.0 se reconstruit avec `--dual-psram` dans les deux commandes Python. Chaque adresse de la PSRAM correspond à une paire de demi-mots contigus, le premier sur `cram0` et le second sur `cram1`. Le pont transmet un mot de 64 bits en deux étapes et attend la réponse de chaque port sollicité. Les masques d’écriture restent indépendants pour chaque octet. Les deux ports conservent le contrôleur asynchrone et l’horloge de 60 MHz. [Documentation matérielle d’Analogue](https://www.analogue.co/developer/docs/openfpga/external-hardware)

La trace conserve la fenêtre et les compteurs de la 0.2.9. `PBY` compte un cycle si au moins un contrôleur PSRAM est occupé. `PRD` et `PWR` additionnent les transactions des deux ports. Quand les deux ports répondent à la même vitesse, une lecture de mot ne demande que deux séquences PSRAM au lieu de quatre. La simulation couvre les rafales, les masques d’écriture, l’ordre des demi-mots et le retour des deux réponses à des cycles différents.

| Essai | Arrêt CDIC 0.2.9 → 0.3.0 | Fenêtre 0.3.0 | Lecture en cours | Écriture en cours | Pont occupé | Débit PSRAM | Images remises |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| *Space Ace* | 1 716 → 2 000 ms | 979 ms | 24,4 % | 14,0 % | 47,0 % | 14,1 Mo/s | 11 |
| Mire linéaire NTSC | 1 808 → 3 206 ms | 2 348 ms | 32,1 % | 15,7 % | 58,2 % | 17,5 Mo/s | 53 |

Dans les deux essais, le pont utilise environ quatre cycles par demi-mot transféré, contre huit sur la 0.2.9. Le débit moyen de la mire passe d’environ 11,4 à 22,6 images remises par seconde sur les fenêtres observées. *Space Ace* affiche encore le message « Your disc may be dirty ». Les deux traces sont figées par `E$Read` et montrent la même fermeture CDIC à `0042ACE8`. La mire signale un manque de données vidéo à 2 954 ms et le premier secteur en retard à 3 365 ms, après l’arrêt CDIC. [Capture Space Ace](/J:/Memories/Screenshots/20261204_121815.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_121627.png)

### Cache de macroblocs persistant

La version « CD-i DVC worker cache » 0.3.1 se reconstruit avec `--worker-cache` dans les deux commandes Python. Le micrologiciel vide le cache au démarrage, puis le conserve entre les commandes de macroblocs. Le seul processeur de macroblocs est l’unique source d’écritures dans la PSRAM des images. Quand il lance l’écriture d’un mot de 64 bits, le cache invalide toutes les entrées qui couvrent ce mot. Une entrée conserve trois mots consécutifs, de sorte que plusieurs entrées peuvent couvrir la même adresse. La réinitialisation invalide le cache entier.

Le banc de test vérifie la conservation des entrées voisines, l’invalidation des entrées qui se chevauchent, le retour à zéro des adresses PSRAM et le remplacement d’une entrée. Les deux contrôleurs PSRAM à 60 MHz et les compteurs de la 0.3.0 sont conservés pour comparer les essais.

| Essai | Arrêt CDIC 0.3.0 → 0.3.1 | Demande de lecture en cours | Images remises par seconde dans la fenêtre mesurée |
| --- | ---: | ---: | ---: |
| *Space Ace* | 2 000 → 1 973 ms | 24,4 → 25,1 % | 11,2 → 9,5 |
| Mire linéaire NTSC | 3 206 → 3 206 ms | 32,1 → 31,8 % | 22,6 → 22,5 |

La mire remet 53 images dans les deux relevés. En 0.3.1, le manque de données vidéo est relevé à 2 978 ms et l’arrêt du CDIC intervient au même temps qu’en 0.3.0. Dans *Space Ace*, le message « Your disc may be dirty » revient et `WST = 000A` indique que l’état publié lors de `E$Read` est celui de la transformée en cosinus inverse. Ce champ décrit un instant et ne mesure pas la durée cumulée de la transformée. Sur ces essais, le cache persistant ne procure pas de gain de débit mesurable. [Capture Space Ace](/J:/Memories/Screenshots/20261204_124443.png) · [Capture de la mire NTSC](/J:/Memories/Screenshots/20261204_124632.png)

### Banc Verilator du processeur de macroblocs

Le banc `cdi_dvc_worker_bench.sv` exécute le VexiiRiscv, le micrologiciel et le pont à deux ports de la 0.3.0. Il transmet des descripteurs synthétiques comme le ferait le décodeur principal et vérifie les pixels produits. La PSRAM est modélisée avec six cycles par transfert et le banc chronomètre chaque commande jusqu’à la fin des écritures. Le réglage `+psram_clocks=1` permet de mesurer l’effet d’une mémoire plus rapide à firmware identique.

Depuis le sous-dossier `fpga` d’un projet préparé avec `--dual-psram`, lancer les commandes suivantes dans WSL. Le chemin du banc suppose que le projet est dans `.quartus-dvc-study/dual-psram`.

```sh
bench_dir=$(mktemp -d)
verilator --binary --timing -j 4 --top-module cdi_dvc_worker_bench -Wno-fatal --Mdir "$bench_dir" \
  ../rtl/bus.svh ../rtl/mpeg/VexiiRiscv.v ../rtl/mpeg/fmv/macroblock_worker.sv \
  ../rtl/mpeg/fmv/worker_firmware_memory.sv ../rtl/mpeg/fmv/dualport_shared_ram.sv \
  core/cdi_dvc_psram.sv ../../../CDiPocket/experiments/dvc/cdi_dvc_worker_bench.sv
"$bench_dir/Vcdi_dvc_worker_bench"
"$bench_dir/Vcdi_dvc_worker_bench" +psram_clocks=1
```

| Commande | Cycles avec la PSRAM à 6 cycles | Cycles avec la PSRAM à 1 cycle |
| --- | ---: | ---: |
| Reconstruction DC 8 × 8 | 209 | 185 |
| Reconstruction avec IDCT 8 × 8 | 2 124 | 2 116 |
| Copie 8 × 8 | 829 | 587 |
| Interpolation demi-pixel avec mélange 8 × 8 | 2 498 | 1 988 |
| Copie 16 × 16 | 1 835 | 1 355 |
| Interpolation demi-pixel avec mélange 16 × 16 | 7 794 | 6 804 |

L’IDCT occupe 1 185 cycles dans les deux essais. L’interpolation avec mélange 16 × 16 gagne environ 13 % quand le modèle mémoire passe de six à un cycle, avec encore 6 804 cycles par commande. Les quatre pixels source de l’interpolation diagonale partagent deux valeurs avec le pixel suivant sur la même ligne. Garder ces valeurs dans les registres du processeur permettrait de supprimer deux chargements par pixel après le premier, tout en gardant les mêmes arrondis. Le banc isole le processeur de macroblocs et son pont. La cadence réelle dépend aussi du mélange de commandes du flux, du décodeur principal et des accès concurrents de l’affichage.

### Interpolation diagonale avec réutilisation des pixels source

La version « CD-i DVC motion » 0.3.2 se reconstruit avec `--worker-motion` dans les deux commandes Python. À chaque pixel, le micrologiciel conserve la somme de la colonne source de droite et la réutilise comme colonne de gauche du pixel suivant. Les deux additions d’arrondi restent dans leur ordre d’origine. Le banc élargi vérifie tous les pixels des blocs 8 × 8 et 16 × 16, y compris avec des positions source non alignées et des valeurs qui sollicitent les arrondis.

| Commande diagonale | Cycles en 0.3.0 | Cycles en 0.3.2 |
| --- | ---: | ---: |
| Copie 8 × 8, source non alignée | 1 778 | 1 740 |
| Copie 16 × 16, source non alignée | 5 706 | 5 508 |
| Mélange 8 × 8 | 2 498 | 2 332 |
| Mélange 16 × 16, source alignée ou non alignée | 7 794 | 7 076 |

Les deux micrologiciels produisent les pixels attendus. Le mélange 16 × 16 demande environ 9,2 % de cycles en moins avec la latence de six cycles par transfert PSRAM. La version est basée sur la 0.3.0 à deux ports et le micrologiciel du processeur de macroblocs occupe 2 744 octets.

Le nouvel essai HDMI a été réalisé avec `CDiDVCCmd` 0.3.2 vérifié dans le menu openFPGA. La mire a été lancée avant *Space Ace*. [Version affichée par la Pocket](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/worker-motion-retest-version.png)

| Essai sur la Pocket | Arrêt CDIC en 0.3.0 | Arrêt CDIC en 0.3.2 | Images remises par seconde dans la fenêtre mesurée |
| --- | ---: | ---: | ---: |
| Mire linéaire NTSC | 3 206 ms | 3 198 ms | 22,6 → 22,3 |
| *Space Ace* | 2 000 ms | 2 001 ms | 11,2 → 11,4 |

La mire signale un manque de données vidéo à 2 948 ms. *Space Ace* réaffiche « Your disc may be dirty ». Les deux captures HDMI montrent 59,950 Hz avec synchronisation stable et le même arrêt `E$Read` suivi de la fermeture à `0042ACE8`. Les durées sont comparables à celles de la 0.3.0. [Capture HDMI de la mire NTSC](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/worker-motion-retest-ntsc-hdmi.png) · [Capture HDMI de Space Ace](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/worker-motion-retest-space-ace-hdmi.png)

### Profil du décodeur sur le flux de la mire

Le banc `cdi_dvc_pipeline_bench.sv` utilise le décodeur vidéo, le processeur de macroblocs, leurs micrologiciels, l’arbitre et le pont PSRAM de la 0.3.0. Il mesure 16 images remises à la file d’affichage après trois images de démarrage. Les accès d’affichage suivent un balayage NTSC modélisé. Le banc alimente directement le FIFO vidéo selon les SCR des paquets MPEG de la mire. Il ne reproduit ni le pilote CD-i qui refuse les paquets en retard, ni le décodage audio.

À partir de la racine de l’espace de travail, préparer les données vidéo.

```sh
python3 CDiPocket/experiments/dvc/prepare_pipeline_stream.py \
  .quartus-dvc-study/av-test-ntsc/mire-ntsc.mpg CDI_MiSTer .quartus-dvc-study
```

Dans `.quartus-dvc-study/dual-psram/fpga`, compiler le banc et exécuter les quatre combinaisons.

```sh
pipeline_dir=$(mktemp -d)
verilator --binary --timing -j 4 --top-module cdi_dvc_pipeline_bench -Wno-fatal --Mdir "$pipeline_dir" \
  -I../rtl -I../rtl/mpeg -I../rtl/mpeg/fmv ../rtl/bus.svh ../rtl/videotypes.svh \
  ../rtl/ddr_mux4.sv ../rtl/mpeg/VexiiRiscv.v ../rtl/mpeg/fmv/*.sv \
  cdi/flag_cross_domain.sv cdi/signal_cross_domain.sv core/cdi_dvc_psram.sv core/cdi_dvc_trace.sv \
  ../../../CDiPocket/experiments/dvc/cdi_dvc_pipeline_bench.sv
"$pipeline_dir/Vcdi_dvc_pipeline_bench"
"$pipeline_dir/Vcdi_dvc_pipeline_bench" +display=0
"$pipeline_dir/Vcdi_dvc_pipeline_bench" +paced=0
"$pipeline_dir/Vcdi_dvc_pipeline_bench" +display=0 +paced=0
```

`mailbox` compte les cycles entre une lecture de descripteur encore occupé et la lecture qui indique sa libération. `sync` relève la même attente lors de la synchronisation de fin d’image. `worker_idle` compte le temps passé par le processeur de macroblocs à attendre une commande. `worker_wait_display` compte un cycle quand le processeur de macroblocs demande la mémoire et que l’arbitre la réserve à l’affichage. Ces attentes peuvent se produire en même temps dans les deux processeurs.

| Alimentation vidéo | Lectures d’affichage | Cycles pour 16 images | Images/s à 60 MHz | Décodeur en attente d’un descripteur libre | Processeur de macroblocs en attente d’une commande | Demande mémoire du processeur pendant un accès d’affichage |
| --- | --- | ---: | ---: | ---: | ---: | ---: |
| Cadencée selon le SCR | Actives | 46 630 005 | 20,59 | 57,3 % | 13,5 % | 20,2 % |
| Cadencée selon le SCR | Coupées | 40 680 548 | 23,60 | 43,9 % | 23,4 % | 0 % |
| FIFO alimentée dès qu’elle a de la place | Actives | 41 002 666 | 23,41 | 65,3 % | 1,6 % | 23,1 % |
| FIFO alimentée dès qu’elle a de la place | Coupées | 32 015 305 | 29,99 | 56,2 % | 2,7 % | 0 % |

Les quatre journaux rapportent les mêmes types d’image et codes temporels. Avec l’alimentation cadencée et l’affichage actif, le processeur de macroblocs attend une commande pendant 6,28 millions de cycles. Sur cette durée, 5,67 millions de cycles coïncident avec un FIFO vidéo de 1 Kio ou moins. En alimentant le FIFO plus tôt, l’attente de commande tombe à 0,65 million de cycles, tandis que la saturation des descripteurs demeure. [Alimentation cadencée](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/pipeline-shared.log) · [Alimentation sans attente du SCR](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/pipeline-unpaced.log)

Avec le FIFO alimenté sans attendre les SCR, l’affichage retient l’arbitrage pendant 9,46 millions des 20,02 millions de cycles où le processeur de macroblocs a une demande mémoire en cours. Supprimer les lectures d’affichage économise 8,99 millions de cycles pour les mêmes images et porte le modèle de 23,41 à 29,99 images/s. Le résultat atteint tout juste la cadence de la mire dans cette fenêtre. Il reste à obtenir un gain avec l’affichage actif sur la Pocket. [Sans affichage, alimentation cadencée](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/pipeline-no-display.log) · [Sans affichage ni attente du SCR](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/pipeline-unpaced-no-display.log)

### Lectures PSRAM en rafales

La variante « CD-i DVC burst PSRAM » 0.3.3 se reconstruit avec `--psram-burst` dans les deux commandes Python. Le contrôleur de la 0.3.0 envoyait une adresse pour chaque paire de demi-mots. La 0.3.3 envoie une adresse de départ par rafale et reçoit jusqu’à 16 demi-mots par puce avant de remettre les mots de 64 bits. Les deux `WAIT` sont suivis indépendamment. Les écritures asynchrones masquées et l’organisation des données sur les deux puces sont conservées. Le contrôleur limite les transactions à moins de 4 µs et cadence les rafales à 20 MHz pour échantillonner les données deux cycles après chaque front montant. [Fiche technique de la PSRAM](https://www.alliancememory.com/wp-content/uploads/pdf/psram/AllianceMemory_128M_LP-PSRAM-CellularRAM_x2stack_AS1C8M16PL-70BIN_August2018-v1.0.pdf)

Le banc `cdi_dvc_psram_burst_tb.sv` vérifie les octets masqués, les retours à zéro d’adresse, les rafales de plusieurs blocs et le décalage des réponses des deux puces. Dans cet essai, une lecture de 12 mots prend 122 cycles. Pour comparer les contrôleurs avec le banc du décodeur, compiler la variante en ajoutant `-GBURST_PSRAM=1` et les fichiers `cdi_dvc_psram_burst.sv` et `cdi_dvc_burst_ram_model.sv` à la commande Verilator.

| Alimentation vidéo, affichage actif | Débit 0.3.0 | Débit avec les rafales | Attente mémoire du processeur pendant un accès d’affichage |
| --- | ---: | ---: | ---: |
| Cadencée selon le SCR | 20,59 images/s | 23,58 images/s | 20,2 → 9,2 % |
| FIFO alimentée dès qu’elle a de la place | 23,41 images/s | 29,09 images/s | 23,1 → 11,4 % |

Ces chiffres concernent 16 images de la mire et un modèle de PSRAM. Avec l’alimentation sans attente du SCR, les 357 688 écritures vidéo des deux modèles concordent dans l’ordre, avec les mêmes adresses, mots et masques d’octets. Le contrôleur utilise quatre banques M10K pour le tampon de rafale. La compilation finale occupe 17 994 ALM sur 18 480 et 280 blocs de RAM sur 308. [Relevé cadencé](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/pipeline-burst-paced.log) · [Relevé avec le tampon M10K](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/pipeline-burst-m10k.log)

Les essais sur la Pocket ont été réalisés dans l’ordre mire puis *Space Ace*, après vérification de la 0.3.3 dans le menu openFPGA. [Capture de la version](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/psram-burst-version-hdmi.png)

| Essai | Arrêt CDIC 0.3.0 | Arrêt CDIC 0.3.3 | Premier manque de données vidéo en 0.3.3 |
| --- | ---: | ---: | ---: |
| Mire linéaire NTSC | 3 206 ms | 8 059 ms | 7 592 ms |
| *Space Ace* | 2 000 ms | 2 130 ms | 1 957 ms |

Les deux essais finissent avec `E$Read` et la fermeture CDIC à `0042ACE8`. La mire remet 125 images dans la fenêtre plafonnée à environ 4,47 s, soit 27,9 images/s sur cette fenêtre. Les compteurs `ELP` et `PRD` ont atteint leur maximum. Le premier retard de secteur et la première erreur hôte de la mire arrivent respectivement à 8 259 et 17 043 ms, après l’arrêt CDIC. Dans *Space Ace*, le message de disque sale revient. Le pont y est occupé pendant 34,2 % de la fenêtre mesurée, contre 47,0 % en 0.3.0. [Capture HDMI de la mire](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/psram-burst-ntsc-hdmi.png) · [Capture HDMI de Space Ace](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/psram-burst-space-ace-hdmi.png)

### Comparaison sur le flux vidéo de Space Ace

Extraire le canal XA à partir du LBA 6912 (`01:34:12`) de l’image `CDI/2352`. Le SCR de ce passage traverse zéro avant le secteur `01:34:68` identifié par la trace du pilote. Le programme d’extraction conserve le délai entre les paquets lors de ce passage par zéro. La séquence vidéo fait 368 × 240 pixels à 25 images/s.

```sh
mkdir -p .quartus-dvc-study/space-ace-pipeline
python3 CDiPocket/experiments/dvc/prepare_pipeline_stream.py \
  "/chemin/Space Ace (USA).bin" CDI_MiSTer .quartus-dvc-study/space-ace-pipeline --start-lba 6912
```

Exécuter le banc du décodeur avec `+clip_dir=../../space-ace-pipeline +frames=24 +paced=0`. Le banc mesure 24 remises à la file après trois images de démarrage, avec une fenêtre d’affichage simulée de 352 × 240 pixels. Pour la mémoire idéale, remplacer `-GBURST_PSRAM=1` par `-GIDEAL_MEMORY=1`. Ce modèle accepte une écriture masquée par cycle et renvoie un mot de 64 bits par cycle après la commande de lecture.

| Variante | Cycles pour 24 images | Images/s à 60 MHz |
| --- | ---: | ---: |
| 0.3.3, affichage actif | 120 719 258 | 11,93 |
| 0.3.3, affichage coupé | 109 673 414 | 13,13 |
| Mémoire idéale, affichage actif | 93 132 125 | 15,46 |
| IDCT matérielle, PSRAM de la 0.3.3, affichage actif | 102 612 632 | 14,03 |
| IDCT matérielle, mémoire idéale, affichage actif | 74 916 482 | 19,22 |

Sur la 0.3.3, l’alimentation cadencée selon le SCR donne le même nombre de cycles que l’alimentation dès que la FIFO le permet. Le processeur de macroblocs attend une commande pendant 0,8 % de la fenêtre. Les états 10 et 11, qui couvrent l’IDCT et l’écriture des pixels reconstruits après l’IDCT, occupent 46,9 % de cette fenêtre. La compensation de mouvement occupe 48,1 %. Avec l’IDCT matérielle, le premier groupe passe de 56,6 à 38,8 millions de cycles, tandis que la compensation de mouvement reste à environ 58 millions de cycles.

Une comparaison avec `+frames=18` et `+write_log` relève exactement les mêmes 567 960 écritures vidéo, adresses et masques compris. Sur la mire NTSC, avec 16 images mesurées et l’affichage actif, l’IDCT matérielle fait passer le débit de 29,09 à 31,83 images/s lorsque la FIFO est alimentée à la demande. L’alimentation cadencée donne 23,58 et 23,62 images/s.

### IDCT matérielle

La variante « CD-i DVC hardware IDCT » 0.3.4 se reconstruit avec `--worker-idct` dans les commandes de préparation et d’empaquetage. Le processeur de macroblocs lui confie un bloc de 8 × 8 coefficients situé dans le descripteur en cours. Le module utilise le port RAM du processeur pendant la transformation et le libère après l’écriture du dernier coefficient. Le micrologiciel conserve le chemin court des blocs à un seul coefficient, la saturation des pixels et l’addition au bloc prédit.

Avec les compteurs détaillés de la 0.3.3, le placement demandait 1 886 blocs logiques sur les 1 848 du FPGA. La 0.3.4 affiche `VID` et `STP` pour dater le premier manque de données vidéo et l’arrêt CDIC. L’IDCT réutilise aussi un additionneur pour les quatre paires de coefficients de sortie.

La compilation finale utilise 18 110 ALM sur 18 480, 280 blocs RAM sur 308 et 60 blocs DSP sur 66. TimeQuest mesure au minimum +0,111 ns de marge. Le paquet `CDiPocket-DVC-hardware-IDCT-0.3.4.zip` est installé sur AP_JEUX dans `Developer.CDiDVCCmd`.

Le banc unitaire compare chaque coefficient sur 128 blocs avec l’IDCT C de la révision de référence. Il couvre notamment un bloc nul, un bloc continu, une seule colonne et des valeurs signées denses. Le module termine un bloc en 416 cycles.

```sh
check_dir=$(mktemp -d)
dvc="$PWD/CDiPocket/experiments/dvc"
python3 "$dvc/prepare_idct_vectors.py" CDI_MiSTer/sw/mpeg_video/pl_mpeg.h > "$check_dir/oracle.c"
gcc -O2 -fwrapv "$check_dir/oracle.c" -o "$check_dir/oracle"
"$check_dir/oracle" > "$check_dir/idct-vectors.hex"
verilator --binary --timing -j 4 --top-module cdi_dvc_idct_tb -Wno-fatal \
  --Mdir "$check_dir/obj" "$dvc/cdi_dvc_idct.sv" "$dvc/cdi_dvc_idct_tb.sv"
(cd "$check_dir" && ./obj/Vcdi_dvc_idct_tb)
```

### Essai HDMI de la 0.3.4

La Pocket affiche le tableau à une ligne de la 0.3.4 et maintient la synchronisation à 59,950 Hz pendant la mire linéaire NTSC. Le premier arrêt CDIC vaut `STP 44BA`, soit 17 594 ms depuis le démarrage de VMPEG, contre 8 059 ms en 0.3.3. Le champ `VID` affiche des tirets dans les captures. L’utilisateur relève l’image 528 avant le redémarrage de la mire, soit environ 17,6 s sur la chronologie du flux à 30000/1001 images/s. Une autre passe atteint au moins l’image 537. [Image 269](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-idct-mire-frame269.png) · [Relevé CDIC](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-idct-mire-end-hdmi.png) · [Image 537](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-idct-mire-frame537.png)

Dans *Space Ace* (USA), le message « Your disc may be dirty » revient. Le premier arrêt CDIC passe de 2 130 à 2 307 ms (`STP 0903`). Le premier manque de données vidéo est relevé à 1 857 ms (`VID 0741`), contre 1 957 ms en 0.3.3. Les deux mesures de la 0.3.4 proviennent du même essai et la sortie HDMI reste synchronisée à 59,950 Hz. [Capture HDMI de Space Ace](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-idct-space-ace-hdmi.png)

### Compensation de mouvement matérielle

La variante 0.3.5 se reconstruit avec `--hardware-motion` dans les commandes de préparation et d’empaquetage. Le micrologiciel conserve l’ordre des descripteurs et transmet les adresses, la largeur du bloc et le mode d’interpolation à `cdi_dvc_motion`. L’IDCT matérielle de la 0.3.4 continue de produire les coefficients des blocs reconstruits.

Le circuit traite deux pixels par cycle de calcul et produit une écriture de 64 bits tous les huit pixels. En interpolation verticale, il conserve deux lignes de référence et lit une seule nouvelle ligne par ligne produite après la première paire. Une tâche de mélange lit aussi une fois la ligne de destination avant de la réécrire. Les rafales restent arbitrées avec les accès de l’affichage et du processeur. Les deux arrondis de la prédiction et du mélange suivent ceux de la fonction C.

Sur le même extrait de *Space Ace*, avec l’affichage actif, la FIFO alimentée à la demande et 24 images mesurées après trois images de démarrage, le débit passe de 14,03 à 21,08 images/s. Les 723 184 écritures vidéo comparées concordent dans l’ordre, adresses, données et masques compris. La première variante, à quatre pixels par cycle, atteignait 21,30 images/s et demandait 1 886 LAB sur les 1 848 disponibles. La variante compacte réutilise ses registres d’adresse pour la configuration et désactive le diviseur inutilisé du processeur de macroblocs. La préparation du micrologiciel vérifie l’absence d’instructions de division. [Profil Verilator](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/resume-space-ace-hardware-motion-compact.log)

Avec une alimentation cadencée selon le SCR, le banc mesure 20,49 images/s sur ces 24 images de *Space Ace*. Sur les 16 images de la mire NTSC, le débit est de 23,89 images/s avec cette cadence d’entrée et de 32,98 images/s lorsque la FIFO est alimentée à la demande.

Le premier placement compact à 60 MHz donne une marge de setup de −0,465 ns entre la RAM de ligne et le registre d’écriture. Un registre intermédiaire sépare la prédiction du mélange, puis les paires de pixels sont décalées dans le mot de sortie. Ce découpage donne 20,99 images/s sur la même fenêtre non cadencée. Les 723 184 écritures restent identiques en poursuivant la simulation jusqu’à l’image suivante, ce qui laisse passer la dernière écriture de la fenêtre. Une variante à 56 MHz sans ce découpage mesure 19,58 images/s avec les mêmes écritures. [Rapport TimeQuest du chemin critique](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-motion-paths-1.txt) · [Profil à 60 MHz](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/resume-space-ace-hardware-motion-pipeline-24.log)

Le circuit final à 60 MHz atteint 20,44 images/s sur *Space Ace* avec la cadence SCR. Sur la mire, il atteint 23,89 images/s avec cette cadence et 32,99 images/s avec la FIFO alimentée à la demande. [Profil *Space Ace* avec la cadence SCR](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/resume-hardware-motion-pipeline-space-ace-paced.log)

Quartus place et route le circuit final à 60 MHz avec 17 945 ALM sur 18 480, 288 M10K sur 308 et 60 DSP sur 66. La marge de setup minimale est de +1,705 ns et la marge minimale du rapport est de +0,041 ns en hold sur l’horloge DVC. Le paquet `CDiPocket-DVC-hardware-motion-0.3.5.zip` est installé dans `Cores/Developer.CDiDVCCmd` sur AP_JEUX. Le manifeste référence `cdi_hmc.rbf_r` et le fichier sur la carte a la même empreinte que le fichier du paquet. [Rapport TimeQuest de la 0.3.5](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/worker-hw-motion-pipeline/fpga/output_files/ap_core.sta.summary)

Le banc unitaire couvre les huit modes, les huit décalages de départ, les blocs 8 × 8 et 16 × 16, les attentes mémoire et le nombre de lectures de lignes.

```sh
check_dir=$(mktemp -d)
dvc="$PWD/CDiPocket/experiments/dvc"
rtl="$PWD/CDI_MiSTer/rtl"
verilator --binary --timing --assert -j 4 --top-module cdi_dvc_motion_tb -Wno-fatal \
  --Mdir "$check_dir/obj" -I"$rtl" "$rtl/bus.svh" \
  "$dvc/cdi_dvc_motion.sv" "$dvc/cdi_dvc_motion_tb.sv"
"$check_dir/obj/Vcdi_dvc_motion_tb"
```

### Essai HDMI de la 0.3.5

La mire linéaire NTSC tourne à 59,950 Hz et redémarre en boucle à l’image 528. Le premier arrêt CDIC vaut `STP 44B9`, soit 17 593 ms, contre 17 594 ms en 0.3.4. Le champ `VID` reste vide. [Relevé HDMI de la mire](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-motion-mire-end-hdmi.png)

*Space Ace* (USA), chargé par son CUE en région Auto, continue après le premier manque de données vidéo à 9 714 ms (`VID 25F2`) et atteint l’écran des scores. Le premier arrêt CDIC est relevé à 40 453 ms (`STP 9E05`). La sortie HDMI reste synchronisée à 59,950 Hz sur ces captures. [Animation après le premier manque de données](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-motion-space-ace-vid-hdmi.png) · [Écran des scores](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-motion-space-ace-hdmi.png)

En lançant une partie, une courte animation est suivie du message « Your disc may be dirty ». La capture d’erreur affiche les mêmes valeurs `VID 25F2` et `STP 9E05` que l’écran des scores. La trace conserve la première occurrence de chaque événement jusqu’au reset du cœur ou au chargement d’un disque. Les valeurs de l’intro restent donc à l’écran pendant l’erreur en partie. Pour identifier la séquence qui échoue, il faut relever l’adresse du dernier secteur livré et le statut de la requête CDIC associée à la partie. [Capture de l’erreur en partie](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-motion-space-ace-gameplay-error.png)

### Trace de la dernière lecture en échec

La version 0.3.6 se reconstruit avec `--read-failure` dans les commandes de préparation et d’empaquetage. Elle conserve le décodeur à 60 MHz de la 0.3.5. La recherche Mode 2 ouvre un relevé avec son LBA de départ et remet à zéro l’âge de la requête. Le CDIC signale chaque secteur remis au pilote. Lorsque le BIOS CD-i 200 lit le statut de clôture à `0042ACFA`, la trace affiche le relevé si le statut est non nul. Chaque échec remplace le précédent et une lecture qui se termine normalement laisse le dernier échec visible.

| Champs | Valeurs en hexadécimal |
| --- | --- |
| `STA` / `WRP` | Statut de clôture et mot bas de l’adresse de l’instruction qui a écrit ce statut, si elle est identifiée |
| `LBL` / `LBH` | Mots bas et haut du secteur demandé au CDIC. Le secteur 150 du CDIC correspond au premier secteur du BIN |
| `SFM` / `SMS` | Dans le bitstream 0.3.6, les libellés sont inversés. `SFM` contient minute et seconde BCD. `SMS` contient la trame BCD et le sous-mode du dernier secteur livré dans cette requête |
| `ELP` / `CNT` | Millisecondes depuis la recherche, plafonnées à `FFFF`, et nombre de clôtures Mode 2 avec un statut non nul |

Le banc Verilator `cdi_dvc_read_failure_trace_tb.sv` vérifie la fermeture normale de l’intro, la capture d’un échec ultérieur, le maintien du relevé après une lecture réussie et le remplacement par un nouvel échec sans secteur livré.

Quartus place et route la 0.3.6 avec 18 050 ALM sur 18 480, 288 M10K sur 308 et 60 DSP sur 66. La plus petite marge TimeQuest est de +0,095 ns. Le manifeste et le bitstream `cdi_read.rbf_r` ont été vérifiés après l’installation sur AP_JEUX. [Rapport TimeQuest de la 0.3.6](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/worker-read-failure/fpga/output_files/ap_core.sta.summary)

En partie dans *Space Ace*, le message « Your disc may be dirty » correspond à `STA 00F4` avec `WRP A60C`. C’est le même chemin dans `cdapdriv` que lors des essais précédents. Le pilote tente de réutiliser un tampon que le consommateur n’a pas encore libéré. `CNT 0003` indique que la trace a enregistré trois clôtures avec un statut non nul. La dernière s’est clôturée 5 830 ms après sa commande de lecture (`ELP 16C6`). [Capture en partie](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/read-failure-space-ace-gameplay.png)

`LBH 0000` et `LBL 292B` donnent le secteur CDIC 10 539, à `02:20:39`, soit le secteur 10 389 du BIN. Le dernier secteur livré est `02:26:24`, secteur 10 824 du BIN, avec le sous-mode `62`. Les en-têtes du BIN confirment ces adresses. L’écart de 435 secteurs correspond à 5,800 s à 75 secteurs/s. Le secteur suivant à `02:26:25` est également un paquet vidéo Mode 2 Form 2. La capture établit le débordement des tampons du pilote sur cette lecture et permet de rejouer le flux précis dans le banc.

Pour rejouer le voisinage de la coupure, partir de l’en-tête de séquence vidéo dans le secteur 10 753 du BIN et conserver les SCR des paquets du canal XA `01 00`. La séquence est à 25 images/s. Le banc du décodeur de la 0.3.5, identique à celui de la 0.3.6, mesure 24 images après trois images de démarrage. Avec les lectures d’affichage et l’entrée cadencée, les 24 images prennent 64 510 634 cycles à 60 MHz, soit 22,32 images/s. En alimentant la FIFO dès que possible, elles prennent 64 557 701 cycles, soit 22,31 images/s. Dans l’essai cadencé, la FIFO vidéo reste au-dessus de 1 Kio. Les états de reconstruction qui couvrent l’IDCT et l’écriture des pixels occupent 52,9 % de la fenêtre. La compensation de mouvement en occupe 40,5 %. [Profil avec cadence SCR](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/gameplay-cutoff-verilator-paced.log) · [Profil FIFO alimentée à la demande](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/gameplay-cutoff-verilator-unpaced.log)

### Ventilation de la reconstruction sur le passage qui coupe

Sur la même fenêtre cadencée, le circuit IDCT est actif pendant 7 969 312 cycles, soit 12,4 % des 64 510 634 cycles mesurés. Les états logiciels 11 et 33, qui couvrent l’application des résidus aux pixels et les blocs constants, durent 27 643 357 cycles, soit 42,9 %. Une requête PSRAM du processeur est en cours pendant 9 120 747 de ces cycles. Ces requêtes peuvent être en cours pendant que le processeur poursuit son travail. [Profil détaillé avec PSRAM](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/reconstruction-psram.log)

Une mémoire idéale ramène les états 11 et 33 à 19 801 780 cycles. Dans ce modèle, la FIFO reste sous 1 Kio pendant une partie de l’essai cadencé, et le débit global de 24,37 images/s dépend aussi de l’alimentation en paquets. Les signatures d’écriture aux 27 limites d’image concordent. À 60 MHz, la cible de 25 images/s donne un budget de 57 600 000 cycles pour 24 images. Il faut économiser 6 910 634 cycles sur la fenêtre avec PSRAM. [Profil avec mémoire idéale](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/reconstruction-ideal.log)

### Reconstruction matérielle des blocs de pixels

La variante 0.3.7 se reconstruit avec `--hardware-reconstruction`. Elle applique les sorties signées de l’IDCT existante ou l’arrondi d’un coefficient DC aux blocs 8 × 8. Pour un bloc prédit, le circuit lit une ligne de huit pixels, y ajoute les résidus signés et sature le résultat sur huit bits. Il écrit une ligne alignée par transaction de 64 bits. Le processeur attend la dernière écriture avant de rendre le descripteur au décodeur. Le circuit reprend le port PSRAM de la boucle d’écriture logicielle et supprime le cache de cette boucle. La trace d’échec conserve les mêmes champs avec `SMS` et `SFM` dans le bon ordre.

Le banc unitaire vérifie 32 blocs constants ou denses, avec et sans prédiction, plusieurs pas de ligne, les bornes de saturation, les données voisines et les attentes mémoire. Sur le voisinage de la coupure dans *Space Ace*, le banc complet compare exactement 777 000 écritures avec la 0.3.6, adresses, données et masques compris. Sur 24 images cadencées, la 0.3.7 mesure 24,39 images/s contre 22,32. L’entrée vidéo passe 18,7 millions de cycles sous 1 Kio, alors qu’elle restait au-dessus de ce seuil en 0.3.6. [Profil cadencé de la 0.3.7](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-reconstruction-new-cutoff.log)

Lorsque la FIFO reçoit les paquets dès qu’elle a de la place, la fenêtre de la coupure atteint 27,16 images/s sur 24 images. Le début de la lecture en partie, à partir du secteur 10 389 du BIN, atteint 25,24 images/s avec l’entrée cadencée. L’extrait précédent de l’introduction reproduit exactement les 723 184 écritures de la 0.3.6. [Fenêtre de la coupure, FIFO alimentée à la demande](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-reconstruction-new-cutoff-unpaced.log) · [Début de la partie, avec cadence SCR](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-reconstruction-new-game-start.log)

L’essai cadencé long part du secteur 10 389 avec `--duration-ms 6500`. Le banc utilise `+frames=150 +cycle_limit=500000000 +paced=1`. Il remet les 150 images en 361 735 587 cycles à 60 MHz, soit 24,88 images/s. Il a accepté 925 540 octets vidéo au dernier relevé. Le secteur 10 824, dernier livré lors de l’échec sur la Pocket en 0.3.6, se termine à l’octet vidéo 854 146 du flux extrait. [Essai cadencé sur la séquence en partie](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-reconstruction-full-paced.log)

La 0.3.7 utilise 17 848 ALM sur 18 480, 286 M10K sur 308 et 60 DSP sur 66. La marge minimale TimeQuest est de +0,080 ns à 60 MHz. Le manifeste et l’empreinte du bitstream `cdi_rec.rbf_r` ont été vérifiés après la copie sur AP_JEUX. [Rapport TimeQuest de la 0.3.7](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/worker-reconstruction/fpga/output_files/ap_core.sta.summary)

Sur la Pocket, *Space Ace* franchit la coupure de la 0.3.6. Le HUD affiche 5 points et 2 vies après une lecture de `02:56:25` à `02:58:63`, au-delà du secteur `02:26:24` où le pilote renvoyait `E$Read`. Le jeu atteint ensuite la saisie du nom. La trace passe de `CNT 0002` à l’écran des scores avant la partie à `CNT 0008` à la saisie du nom. Elle y affiche `STA 060A` et `WRP ----`. `CNT` inclut donc des clôtures avec lesquelles le jeu poursuit son déroulement. [Capture en partie](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-reconstruction-space-ace-gameplay-hdmi.png) · [Saisie du nom](/C:/Users/fredg/CDi_Pocket/.quartus-dvc-study/hardware-reconstruction-space-ace-game-end-hdmi.png)
