# États instantanés du CD-i

L’inventaire part du cœur **1.0** et d’une partie avec le décodeur MPEG au repos. Le premier banc exerce les commandes de capture et de restauration du pont openFPGA avec un état synthétique.

## État à restaurer

| Bloc | État à inventorier pour la capture |
| --- | --- |
| 68070 et bus | Registres du TG68K, PC et registre d’état. Inclure les registres de périphériques du 68070, les minuteries, les interruptions, le DMA et les données série en attente. Choisir le point de capture selon l’état du bus et de la micro-instruction. |
| SDRAM et ROM | Conserver les deux banques de RAM du CD-i. Vérifier aussi la RAM visible dans l’espace DVC même au repos. Les ROM peuvent être chargées par la procédure habituelle. Identifier les ROM attendues et prendre en compte l’état de la modification du BIOS utilisée par Autoplay. |
| MCD212 et affichage | Registres et palette, position dans l’image et parité du champ, pointeurs des listes vidéo et état nécessaire pour reprendre le décodage des lignes. Un point de capture choisi à une frontière vidéo peut réduire les tampons à exporter. |
| CDIC et audio | RAM interne de 16 Kio, commandes, interruptions, état du DMA, pointeurs des tampons et phase de lecture des secteurs. Conserver l’état du décodeur ADPCM et les échantillons encore utiles à la reprise. |
| Disque côté openFPGA | Identité du disque actuellement actif, piste, secteur et phase de lecture. Terminer la requête en cours avant la capture. Le cache de secteurs peut être relu depuis le disque si sa reconstruction remet les mêmes données à disposition au bon moment. |
| SLAVE, servo et commandes | Registres et RAM du 68HC05, état du lien série, requêtes du servo et données de pointage en attente. |
| NVRAM et horloge | Traiter séparément l’image de mémoire vue par le jeu, les fichiers `.nvr` sur la carte et la date fournie au démarrage. Définir le comportement attendu si une reprise précède une sauvegarde interne plus récente. |

Les points d’entrée se trouvent dans le [68070](../../src/fpga/cdi/scc68070.sv), le [TG68K](../../src/fpga/cdi/tg68k/TG68KdotC_Kernel.vhd), le [MCD212](../../src/fpga/cdi/mcd212.sv), le [CDIC](../../src/fpga/cdi/cdic.sv), le [SLAVE](../../src/fpga/cdi/uc_68hc05.sv) et la [gestion du disque](../../src/fpga/core/cdi_pocket_disc.sv).

Dans le cœur actuel, désactiver `run` déclenche un reset CD-i et réinitialise des éléments de la lecture du disque. La capture devra donc disposer de son propre signal de pause et donner accès à la SDRAM pendant que la machine est figée. Le rafraîchissement SDRAM et le pont openFPGA doivent continuer à fonctionner. [Commande de reset et accès SDRAM](../../src/fpga/core/cdi_pocket_system.sv) · [État de lecture du disque](../../src/fpga/core/cdi_pocket_disc.sv)

## Prototype du transfert openFPGA

Le banc utilise le module `core_bridge_cmd` du projet. Il simule les commandes `0x00A0` et `0x00A4`, relève l’adresse et la taille de l’image et vérifie les réponses pendant et après le transfert. L’image de 8 268 octets contient un PC, un mot de RAM et une position de disque synthétiques, suivis de données de test. Le banc transfère deux blocs de 4 Kio et un bloc final de 76 octets. Il rejette 16 tentatives incompatibles ou incomplètes, puis restaure un état valide et retrouve le résultat attendu au pas suivant. [Banc Verilator](../../sim/cdi_pocket_savestate_transport_tb.sv) · [Commandes openFPGA](https://www.analogue.co/developer/docs/openfpga/host-target-commands#0x00a0)

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -DCDI_POCKET_TEST_DATATABLE -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_savestate_transport_tb --Mdir "$cdi_sim" \
  src/fpga/core/cdi_savestate_format.sv experiments/savestate/cdi_savestate_validator.sv \
  sim/cdi_pocket_savestate_transport_tb.sv sim/cdi_pocket_nvram_tb.sv \
  src/fpga/core/core_bridge_cmd.v src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_transport_tb"
```

## Format de fichier v1

Le fichier contient un en-tête fixe de **64 octets**, suivi des données d’état en ordre gros-boutiste. La disposition `CDI1` fixe l’ordre et la taille des blocs du CD-i de base. La disposition `TEST` sert au banc historique du pont et contient trois mots de 32 bits suivis de 2 048 mots de remplissage. [Définition HDL](../../src/fpga/core/cdi_savestate_format.sv)

| Décalage | Taille | Valeur |
| --- | ---: | --- |
| `0x00` | 4 | Signature ASCII `CDIS` |
| `0x04` | 4 | Version du format, `1` |
| `0x08` | 4 | Taille totale, en-tête compris |
| `0x0C` | 4 | Identifiant de disposition, `0x43444931` pour `CDI1` ou `0x54455354` pour le banc `TEST` |
| `0x10` | 4 | Bit 0 pour la région effective, `0` PAL ou `1` NTSC. Bit 1 pour le patch Autoplay appliqué à la ROM. Autres bits à zéro. |
| `0x14` | 4 | CRC-32/MPEG-2 du BIOS original `boot0.rom` |
| `0x18` | 4 | CRC-32/MPEG-2 du SLAVE original `boot1.rom` |
| `0x1C` | 4 | CRC-32/ISO-HDLC de tous les octets qui suivent l’en-tête |
| `0x20` | 32 | Empreinte SHA-256 du disque. Trente-deux octets nuls représentent un tiroir sans disque. |

L’empreinte du disque prend le préfixe ASCII `CDiPocket disc identity v1` suivi d’un octet nul. Le type `01` couvre un CUE à fichier unique et concatène le CUE puis son BIN ou ISO. Le type `02` couvre le fichier CDIP seul. Après l’octet de type, chaque fichier est précédé de sa taille codée sur huit octets en ordre gros-boutiste. L’empreinte se calcule sur le contenu brut. Déplacer les fichiers sans changer leurs octets conserve l’empreinte. Réécrire le CUE ou remplacer le disque par une image différente de même taille la modifie. La référence Python lit le disque par blocs de 1 Mio. [Calcul de l’empreinte](disc_identity.py)

```bash
python experiments/savestate/disc_identity.py "Titre.cdip"
python experiments/savestate/disc_identity.py "Titre.iso" --cue "Titre.cue"
```

Le [validateur](cdi_savestate_validator.sv) vérifie les écritures séquentielles et le CRC au fil de la réception. L’adresse zéro ouvre un nouvel envoi. La requête de restauration valide et consomme cet envoi, y compris si un champ est incompatible. La comparaison utilise la région et l’identité actives au moment de la requête. Le validateur conserve l’en-tête, le CRC et la position de réception en mémoire interne.

Pour une charge de 1 Mio, la synthèse Quartus du validateur seul estime 435 ALM et compte 565 registres, avec zéro bit de RAM de bloc. Cette mesure couvre la validation. Le stockage de transit, le placement et les marges de timing du cœur restent à mesurer.

Les blocs de transfert peuvent changer de taille sans modifier le fichier. Le transfert devra revérifier les identités après la mise en pause et garder le rafraîchissement SDRAM actif.

## Identités calculées par le cœur

Le diagnostic reprend le CRC du BIOS original et exporte l’état du patch Autoplay. Le CRC du SLAVE suit les 8 192 octets effectivement copiés dans sa ROM. Le lecteur calcule le SHA-256 au format v1 en lisant les fichiers actifs par blocs de 4 Kio. Il donne la priorité au jeu entre deux lectures d’empreinte. En cas de pause, la lecture APF déjà engagée se termine et la suivante attend la reprise. [Lecteur](../../src/fpga/core/cdi_pocket_disc.sv) · [Calcul par blocs](../../src/fpga/core/cdi_disc_identity.sv)

Le calcul SHA-256 du diagnostic utilise une RAM pour les seize mots du bloc, une ROM pour les constantes et un additionneur partagé. Il conserve les mêmes empreintes que la référence Python. Le calcul prend davantage de temps sur les gros disques. Pour le premier essai via Memories, utiliser un petit CDIP et attendre son identification.

La notification d’un échange invalide immédiatement l’ancienne empreinte. Le cœur publie le nouveau résultat après avoir lu l’image complète et pris en compte le montage. Une lecture d’empreinte incomplète laisse l’identité indisponible et le disque reste lisible. L’éjection publie l’empreinte nulle quand le tiroir est vide. Les essais couvrent un remplacement de même taille en cours de calcul, le CUE à longueur non multiple de quatre, la lecture normale pendant le calcul et les limites de remplissage d’un bloc SHA-256. [Banc du lecteur](../../sim/cdi_pocket_disc_tb.sv) · [Vecteurs SHA-256](../../sim/cdi_sha256_stream_tb.sv)

La macro de compilation `CDI_POCKET_PAUSE_DIAGNOSTIC=1` active ces lectures et rend le résultat observable sur le pont.

| Adresse | Valeur |
| --- | --- |
| `0x14000018` | Bit 0 pour la disponibilité, bit 1 pour NTSC, bit 2 pour le patch Autoplay |
| `0x1400001C` | CRC-32/MPEG-2 du BIOS original |
| `0x14000020` | CRC-32/MPEG-2 du SLAVE |
| `0x14000024` à `0x14000040` | SHA-256 du disque, en huit mots de poids fort à poids faible |

Le bit de disponibilité doit être valide avant d’utiliser ces valeurs. Le temps de lecture d’un disque complet et son effet sur le débit du lecteur restent à mesurer sur la Pocket. Le transfert des mémoires et l’activation des commandes Save States suivent cette étape.

La synthèse isolée du calcul d’empreinte estime 1 523 ALM et compte 32 768 bits de RAM de bloc pour le tampon de 4 Kio. Le placement et les marges de timing du diagnostic complet restent à vérifier.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
cdi_core=src/fpga/core
verilator --binary --timing -Wno-fatal -GTRACK_IDENTITY=1 \
  --top-module cdi_pocket_disc_tb --Mdir "$cdi_sim" sim/cdi_pocket_disc_tb.sv \
  "$cdi_core"/{cdi_pocket_disc,cdi_disc_path,cdi_cue,cdi_disc_identity,cdi_sha256_stream}.sv \
  src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_disc_tb" +MEDIA_IDENTITY
"$cdi_sim/Vcdi_pocket_disc_tb" +MEDIA_SNAPSHOT
```

## Disposition CDI1 pour le CD-i sans DVC

Le premier profil vise un diagnostic démarré sans charger `boot2.rom`, selon le critère actuel du séquenceur de pause. Le décodeur MPEG est alors désactivé. Le 68070 peut encore adresser certaines plages de RAM de la cartouche, donc la capture prévoit de les conserver. La plage CPU `0xD00000–0xDFFFFF` correspond à `0x100000–0x1FFFFF` dans la SDRAM. La plage CPU `0xE80000–0xEFFFFF` correspond à `0x280000–0x2FFFFF` et son accès normal dépend aussi de `mpeg_ram_enabled`. Les deux banques de RAM de base occupent les 512 Kio qui commencent à `0x000000` et à `0x080000` côté SDRAM. [Sélection CPU](../../src/fpga/cdi/cditop.sv) · [Adressage physique](../../src/fpga/cdi/mcd212.sv) · [Autorisation de pause](../../src/fpga/core/cdi_pocket_system.sv)

| Décalage dans le fichier | Octets | Bloc |
| --- | ---: | --- |
| `0x000000` | `0x40` | En-tête `CDIS` v1 |
| `0x000040` | `0x100000` | RAM CD-i, banque 0 puis banque 1, en ordre physique |
| `0x100040` | `0x100000` | Fenêtre RAM cartouche à partir de `0x100000` |
| `0x200040` | `0x80000` | Fenêtre RAM cartouche à partir de `0x280000` |
| `0x280040` | `0x4000` | RAM du CDIC, 8 192 mots de 16 bits |
| `0x284040` | `0x2000` | RAM du MK48T08, adresses `0x0000–0x1FFF` |
| `0x286040` | `0x300` | Palette MCD212, 256 entrées RGB de trois octets |
| `0x286340` | `0x100` | Partie modifiable de la mémoire du SLAVE, adresses `0x00–0xFF` |
| `0x286440` | `0x100` | Files audio CDIC, 64 mots de 16 bits à gauche puis 64 à droite |
| `0x286540` | `0x10` | Réservé à la RAM de l’afficheur U3090MG. Le modèle actuel utilise seulement l’état du bus I²C. |
| `0x286550` | `0x8000` | Données du cache disque, deux lignes de 4 096 mots de 32 bits |
| `0x28E550` | `0x08` | Phase CDIC, quatre compteurs et 20 bits réservés à zéro |
| `0x28E558` | `0x118` | 70 mots du SCC68070 et du TG68K |
| `0x28E670` | `0x234` | 141 mots du MCD212, y compris les plages réservées de son port |
| `0x28E8A4` | `0x34` | 13 mots des registres du CDIC |
| `0x28E8D8` | `0x0C` | 3 mots du lecteur audio |
| `0x28E8E4` | `0x1C` | 7 mots du décodeur XA |
| `0x28E900` | `0x10` | Deux mots d’état par file audio, gauche puis droite |
| `0x28E910` | `0x18` | 6 mots du lecteur, dont les numéros de groupe et bits valides du cache |
| `0x28E928` | `0x30` | 12 mots du SLAVE |
| `0x28E958` | `0x28` | 10 mots des périphériques du SLAVE, du mixeur et de la RTC |
| `0x28E980` | `0x10` | 4 mots du pointeur |

La taille totale est de **2 681 232 octets** (`0x28E990`), en-tête compris. Les zones sont alignées sur quatre octets. Chaque mot est sérialisé octet de poids fort en premier, la palette dans l’ordre rouge, vert, bleu, et les mémoires suivent leurs adresses croissantes. La zone de transit commence à `0x1000000`. La définition du format fixe les tailles, les premiers mots et la largeur de chaque section. [Définition HDL](../../src/fpga/core/cdi_savestate_format.sv)

Le cache disque doit revenir avec ses étiquettes avant de délivrer le premier tick à 75 Hz. Le séquenceur doit attendre que les requêtes APF et les réponses de cache soient acquittées. Les bascules de rendez-vous et leurs synchroniseurs restent propres à la session en cours, avec requêtes et acquittements au même niveau. Le générateur SDRAM garde le rafraîchissement actif. Le MCD212 restaure sa position de reprise et attend que le balayage retrouve cette position. L’I²S continue sa cadence et reprend les échantillons du mixeur restauré. La restauration de la RAM du MK48T08 intervient après validation de l’image, avec la même session de sauvegarde par disque. Le comportement de la prochaine écriture `.nvr` doit encore être testé. [Pause](../../src/fpga/core/cdi_savestate_pause.sv) · [Balayage vidéo](../../src/fpga/cdi/mcd212.sv) · [Sortie audio](../../src/fpga/core/cdi_pocket_audio.sv) · [Sauvegarde par disque](../../src/fpga/core/cdi_pocket_nvram.sv)

### Phase des cadences du CDIC

Dans le mot de 64 bits des cadences, les bits `43:26` contiennent le compte à rebours des secteurs (0 à 88 199), `25:17` celui du XA (0 à 174), `16:8` celui du CDDA (0 à 149) et `7:0` celui du MPEG (0 à 146). Un compteur à zéro émet au premier front audio après reprise. Le séquenceur du diagnostic attend la publication du dernier secteur, fige la source des ticks et laisse passer les impulsions encore en transit. Il demande ensuite l’arrêt du MCD212, qui fige aussi le CDIC et l’audio avec `av_step`. À la reprise, la source reste figée pendant le retour du balayage. L’audio et le lecteur retrouvent ainsi leurs autorisations avant le premier tick. [Générateur](../../src/fpga/cdi/cdic_clock_gen.sv) · [Séquenceur](../../src/fpga/core/cdi_savestate_pause.sv) · [Consommateurs](../../src/fpga/cdi/cditop.sv)

Le chemin de restauration accepte `snapshot_phase_write` sur `clk30` pendant `snapshot_access_ready`. Après cette écriture, la disponibilité retombe jusqu’à l’acquittement dans le domaine audio. La pause reste en place pendant ce chargement, même si l’hôte lève sa demande. Un reset de la machine annule le chargement en cours et remet les compteurs à zéro. Le moteur CDI1 vérifie les plages des compteurs avant la restauration et attend leur acquittement après avoir restauré les autres blocs. [Raccordement Pocket](../../src/fpga/core/cdi_pocket_system.sv)

Le banc active le port `PHASE_CONTROL` du générateur. Il vérifie les quatre cadences après une pause et après rechargement de la même phase, à chaque cycle audio pendant 90 000 cycles. Une restauration avec les quatre compteurs à zéro vérifie les impulsions dès la reprise. Le test couvre aussi un reset pendant le passage d’un chargement entre les deux horloges. Le cœur principal utilise le générateur libre.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -Wno-fatal --top-module cdi_savestate_cdic_phase_tb --Mdir "$cdi_sim" \
  sim/cdi_savestate_cdic_phase_tb.sv src/fpga/cdi/cdic_clock_gen.sv src/fpga/cdi/flag_cross_domain.sv
"$cdi_sim/Vcdi_savestate_cdic_phase_tb"
```

## Prototype de pause du processeur

Le banc GHDL exécute le vrai TG68K du projet avec un petit programme 68070 et une mémoire à réponse différée. Il demande une pause pendant une lecture, pendant une écriture et entre deux transactions. Dans chaque cas, la transaction déjà lancée se termine une seule fois et la pause bloque les nouvelles requêtes via `clkena_in`. Après la reprise, les **90 premières transactions** concordent avec l’exécution continue, y compris les écritures et le contenu final de la RAM. Le banc vérifie aussi que le PC, `D0` et le mot de RAM restent stables pendant la pause. [Banc GHDL](../../sim/cdi_pocket_savestate_cpu_pause_tb.vhd)

Ce banc utilise une mémoire et un arbitrage simulés. Le point de capture commun au 68070, au CDIC, à la vidéo et à l’audio est décrit dans la séquence de pause du diagnostic. [Séquence de pause](#raccordement-au-cœur-pocket)

Depuis la racine du projet, exécuter sous Bash avec GHDL.

```bash
(
  set -e
  cdi_src=$PWD
  cdi_cpu="$cdi_src/src/fpga/cdi/tg68k"
  cdi_sim=$(mktemp -d)
  cd "$cdi_sim"
  ghdl -a --std=08 -fsynopsys "$cdi_cpu/TG68K_Pack.vhd" "$cdi_cpu/TG68K_ALU.vhd" \
    "$cdi_cpu/TG68KdotC_Kernel.vhd" "$cdi_cpu/tg68dotc_verilog_wrapper.vhd" \
    "$cdi_src/sim/cdi_pocket_savestate_cpu_pause_tb.vhd"
  ghdl -e --std=08 -fsynopsys cdi_pocket_savestate_cpu_pause_tb
  ghdl -r --std=08 -fsynopsys cdi_pocket_savestate_cpu_pause_tb --assert-level=error --ieee-asserts=disable-at-0
  ghdl -r --std=08 -fsynopsys cdi_pocket_savestate_cpu_pause_tb -gTEST_RESTORE=true \
    --assert-level=error --ieee-asserts=disable-at-0
)
```

### Encodage des registres du TG68K

Le TG68K exporte **56 mots de 32 bits**, soit 224 octets avant ajout des périphériques du SCC68070. Le port lit le mot sélectionné par `snapshot_addr`. Une écriture avec `snapshot_write` prend effet au front montant de `clk` si `snapshot_hold` est actif, `clkena_in` à zéro et le reset externe relâché. Le séquenceur qui utilisera ce port devra avoir fini le dernier accès bus avant de maintenir la capture ou la restauration. L’ordre des mots ci-dessous est relatif au bloc TG68K. [Interface VHDL](../../src/fpga/cdi/tg68k/tg68dotc_verilog_wrapper.vhd)

| Mots | Contenu |
| --- | --- |
| 0–15 | Registres D0–D7 et A0–A7 |
| 16–20 | USP, PC courant, PC temporaire, PC de l’instruction en exécution et PC du dernier opcode lu |
| 21–30 | Lectures retenues, opérandes, donnée d’écriture, adresse et déplacements, opcodes et extension de champ de bits |
| 31–44 | Contrôle du bus, masques, interruption, registre d’état, index de micro-instruction, décodage en cours, reset et sélecteurs de registres |
| 45–46 | VBR, CACR, SFC et DFC |
| 47–55 | Drapeaux de l’ALU et accumulateurs de multiplication et de division |

Avec `TEST_RESTORE=true`, le banc lit les 56 mots, continue l’exécution pour faire évoluer le processeur et la RAM, puis réinitialise le TG68K avant de restaurer les mots et la RAM d’essai. Il compare les 160 accès avec l’exécution continue pour quatre points de capture. Les trois premiers couvrent la fin d’une lecture, la fin d’une écriture et un arrêt entre deux accès. Le dernier est placé au milieu d’une division. Le programme vérifie aussi le quotient et le reste. Le port de restauration reste raccordé au banc jusqu’à l’ajout du transfert des états dans le cœur. [Banc GHDL](../../sim/cdi_pocket_savestate_cpu_pause_tb.vhd)

## Accès à la SDRAM pendant la pause

Le [séquenceur](../../src/fpga/core/cdi_savestate_pause.sv) attend le CPU, le DMA et les commandes du CDIC. Il demande ensuite au lecteur de finir ses accès et attend la publication du dernier secteur par le CDIC. Il demande alors l’arrêt de la vidéo et de l’audio et attend leur acquittement ainsi que la fin des accès SDRAM. Durant la pause, le rafraîchissement a priorité sur la lecture ou l’écriture de l’état. Si la pause est levée pendant une écriture, le module attend sa fin avant de rendre la mémoire au cœur.

Le banc combine le pont openFPGA et le contrôleur SDRAM du projet avec un hôte et une puce SDRAM simulés. Il retarde la réponse à une commande de lecture `0x0180`, puis vérifie que la capture attend aussi la fin d’un accès SDRAM lancé au même moment. Il relit quatre mots, observe les commandes de rafraîchissement sur le bus et vérifie qu’une écriture de restauration aboutit avant la reprise. [Banc Verilator](../../sim/cdi_pocket_savestate_sdram_tb.sv)

Le banc simule les acquittements du CPU, du CDIC, du cache disque, de la vidéo et de l’audio. Le pont et les horloges mémoire restent actifs pendant ces opérations.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -DCDI_POCKET_TEST_DATATABLE -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_savestate_sdram_tb --Mdir "$cdi_sim" \
  sim/cdi_pocket_savestate_sdram_tb.sv sim/cdi_bios_loader_tb.sv sim/cdi_pocket_nvram_tb.sv \
  src/fpga/core/cdi_savestate_pause.sv src/fpga/core/cdi_pocket_sdram.sv \
  src/fpga/core/core_bridge_cmd.v src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_sdram_tb"
```

### Copie par pages vers la zone de transit

Le moteur copie **640 pages de 4 Kio**, soit 2,5 Mio, entre la RAM utilisée par le CD-i et la zone de transit. Les pages commencent à `0x1000040` côté transit, après l’en-tête. Les 128 dernières pages correspondent à la fenêtre physique `0x280000–0x2FFFFF` côté CD-i. Le même tampon sert à la capture et à la restauration. La lecture utilise des rafales de quatre mots de 16 bits. Le rafraîchissement conserve la priorité entre deux accès. [Moteur de copie SDRAM](../../src/fpga/core/cdi_savestate_sdram_copy.sv)

Le diagnostic `CDI_POCKET_PAUSE_DIAGNOSTIC=1` permet de mesurer la capture vers la zone de transit. Une fois la pause acquittée, écrire à `0x1400004C` la première page dans les bits `9:0` et le nombre de pages dans les bits `19:10`. Écrire `0x80000000` à la même adresse assemble le fichier complet lorsque les identités sont prêtes. En lecture, les bits 0, 1 et 2 indiquent respectivement une opération en cours, la fin ou l’erreur. `0x14000050` retourne le nombre de cycles à `clk30` après une opération réussie. Une nouvelle commande reçue pendant la capture laisse la première se terminer. [Pont du diagnostic](../../src/fpga/core/core_top.v)

La synthèse isolée place le tampon de 2 048 × 16 bits dans **32 768 bits de RAM de bloc**. Le banc utilise le contrôleur SDRAM du projet et simule les deux banques exploitées par le cœur. Il vérifie les deux sens, le rafraîchissement, les bornes et l’annulation d’une capture pendant une écriture. L’option `+ALL` contrôle chaque mot des 640 pages. La capture prend **11 032 493 cycles** et la restauration **11 032 497 cycles**, soit environ **368 ms** dans chaque sens à 30 MHz, hors mise en pause et accès à la carte microSD. [Banc de copie SDRAM](../../sim/cdi_pocket_savestate_copy_tb.sv)

Le port d’état du système expose les adresses natives du 68070, du MCD212, du CDIC, du lecteur, des périphériques et de la NVRAM avec les numéros de bloc 0 à 5 dans cet ordre. Le sérialiseur utilise ces ports pendant la pause et attend l’acquittement des écritures du cache disque. [Port d’état système](../../src/fpga/core/cdi_pocket_system.sv)

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_savestate_copy_tb --Mdir "$cdi_sim" \
  sim/cdi_pocket_savestate_copy_tb.sv sim/cdi_bios_loader_tb.sv \
  src/fpga/core/{cdi_savestate_format,cdi_savestate_sdram_copy,cdi_pocket_sdram}.sv src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_copy_tb"
"$cdi_sim/Vcdi_pocket_savestate_copy_tb" +ALL
```

### Assemblage et validation de l’image complète

Après la copie des 640 pages, le moteur sérialise les sections locales dans la SDRAM. Il relit ensuite le contenu par rafales pour calculer le CRC-32/ISO-HDLC et écrit l’en-tête en dernier. Pour une restauration, il vérifie d’abord la taille réellement reçue et l’en-tête, puis parcourt les octets stockés pour contrôler le CRC, les octets réservés et les quatre compteurs du CDIC. La région effective, l’état d’Autoplay, les deux CRC de ROM et le SHA-256 du disque doivent encore correspondre au moment où les écritures deviennent possibles. Les adresses des deux étiquettes du cache viennent après ses données, et la phase des cadences du CDIC est appliquée en dernier. [Moteur d’image](../../src/fpga/core/cdi_savestate_image.sv) · [Sérialiseur des ports locaux](../../src/fpga/core/cdi_savestate_local.sv)

Le banc complet compare chaque section de la capture à un contenu de référence et vérifie le CRC par octet. Il essaie des tailles incorrectes, une mauvaise version ou disposition, des identités incompatibles, une altération dans la dernière portion du fichier, une cadence hors plage et des octets réservés modifiés avec un CRC recalculé. Il détecte toute écriture dans la machine avant la validation. Il écrase ensuite la RAM et les ports d’état simulés et vérifie leur restauration à partir de la même image. [Banc du fichier CDI1](../../sim/cdi_pocket_savestate_image_tb.sv)

La synthèse isolée du moteur complet estime **830 ALM** et conserve le tampon de **4 Kio** en RAM de bloc. Quartus termine aussi l’analyse et l’élaboration du diagnostic Pocket.

Le diagnostic Pocket déclenche la capture. Le banc CDI1 exerce l’application d’une image complète et la reprise des cadences. Le profil APF décrit ci-dessous relie ces opérations aux commandes natives.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -Wno-fatal --top-module cdi_pocket_savestate_image_tb \
  --Mdir "$cdi_sim" src/fpga/core/{cdi_savestate_format,cdi_savestate_local,cdi_savestate_sdram_copy,cdi_savestate_image}.sv \
  sim/cdi_pocket_savestate_image_tb.sv src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_image_tb"
```

### Transfert par les commandes natives de la Pocket

Le profil `CDI_POCKET_SAVESTATE_DIAGNOSTIC=1` expose l’image CDI1 à l’adresse APF `0x18000000`. La commande `0x00A0` acquiert la pause, assemble l’image dans la SDRAM et attend le préchargement des 256 premiers mots. Le pont conserve la réponse du mot précédent, y compris le dernier mot du fichier, pour respecter la lecture différée de l’APF. La pause se termine après la lecture du fichier ou l’expiration d’un transfert abandonné. [Pont SPI](../../src/fpga/apf/io_bridge_peripheral.v) · [Séquence APF](https://www.analogue.co/developer/docs/openfpga/core-boot-process#runtime)

La première requête `0x00A4` prépare la réception. L’APF écrit l’image avant de demander la restauration. Le récepteur contrôle l’ordre des adresses, la longueur et le débordement éventuel de la FIFO. Il attend que les écritures soient terminées en SDRAM et que la pause soit acquittée avant de lancer le validateur CDI1. Dès que le validateur autorise les écritures dans la machine, le séquenceur garde la pause et diffère les changements de disque ou de région jusqu’à la fin de la restauration. Un Reset Enter conserve son rôle de reset. [Interface APF](../../src/fpga/core/cdi_savestate_apf.sv) · [Interverrouillage](../../src/fpga/core/cdi_pocket_pause_control.sv)

Deux FIFO de 1 024 mots traversent les domaines à 74,25 et 30 MHz. Les accès de transit laissent la priorité au rafraîchissement. Le MCD212 diffère les nouvelles requêtes pendant un accès APF à la SDRAM. Ses acquittements restent liés à ses propres accès mémoire. [Arbitrage SDRAM](../../src/fpga/core/cdi_pocket_system.sv) · [MCD212](../../src/fpga/cdi/mcd212.sv)

Le banc utilise le vrai décodeur de commandes APF et vérifie les 2 681 232 octets dans chaque sens. Il couvre la lecture différée, une adresse répétée, l’upload incomplet ou désordonné, le débordement, l’expiration et une nouvelle sauvegarde juste après une restauration. Il simule la SDRAM et le signal de fin du moteur CDI1. Le banc CDI1 vérifie séparément le CRC, les identités et la restauration des blocs. [Banc APF](../../sim/cdi_pocket_savestate_apf_tb.sv) · [Banc CDI1](../../sim/cdi_pocket_savestate_image_tb.sv)

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -DCDI_POCKET_TEST_DATATABLE -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_savestate_apf_tb --Mdir "$cdi_sim" \
  src/fpga/core/{cdi_savestate_format,cdi_savestate_apf,cdi_savestate_image,cdi_savestate_local,cdi_savestate_sdram_copy}.sv \
  src/fpga/core/core_bridge_cmd.v src/fpga/apf/common.v \
  sim/{cdi_pocket_savestate_apf_tb,cdi_bios_loader_tb,cdi_pocket_nvram_tb}.sv
"$cdi_sim/Vcdi_pocket_savestate_apf_tb"
```

La révision Quartus `ap_core_savestate` produit le diagnostic `Retr0Spect2.CDiState`. Le paquet utilise les ROM BIOS et SLAVE placées dans `Assets/cdi/common`, le profil CD-i de base, les images CDIP et une NVRAM volatile. [Révision Quartus](../../src/fpga/ap_core_savestate.qsf) · [Assemblage du paquet](package.py)

Le profil avec CUE et CDIP atteint 19 609 ALM avec le premier SHA-256 et 18 776 ALM avec le SHA-256 compact, pour 18 480 disponibles. La révision de diagnostic utilise donc uniquement les CDIP pour le premier essai matériel de Memories. La compilation du diagnostic CDiState 0.1.0 utilise 18 150 ALM sur 18 480 et 144 blocs RAM sur 308. La plus petite marge rapportée par TimeQuest est de +0,046 ns.

Le premier essai sur Pocket OS 3.0 affiche « Save not supported ». Le journal confirme le chargement du CD audio et du bitstream CDiState, puis s’arrête au démarrage sans commande de sauvegarde enregistrée. La version 0.1.1 reprend le même bitstream et passe `sleep_supported` à `true` pour tester la déclaration de Memories. Le contrôle d’identité reste actif avant toute capture. [Manifeste openFPGA](https://www.analogue.co/developer/docs/openfpga/core-definition-files/core-json#framework)

Avec la 0.1.1, le journal confirme que `0x00A0` annonce la capture disponible et que la Pocket demande sa création. Le cœur renvoie 35 fois le statut occupé, puis le code 3 avant toute lecture du fichier par la Pocket. La 0.1.2 donne accès à Pause flags, Capture flags et Capture cycles dans Core Settings avec le même bitstream.

La Pocket a créé une capture de Pocket CD Audio Test en PAL avec CDiState 0.1.2. La charge CDI1 contient les 2 681 232 octets attendus. Le CRC de la charge et le SHA-256 du CDIP correspondent. Les octets réservés sont à zéro et les compteurs CDIC sont dans leurs plages. La restauration affiche « Loading Failed ». Les journaux de cet essai ne contiennent pas la commande de restauration. Le refus se reproduit avec le même disque et la même région dans un cœur déjà lancé. La 0.1.3 affiche aussi APF state bytes. Dans une session sans capture préalable, la valeur de 2 681 232 indique que le pont a traité une commande de restauration.

L’essai matériel avec le CD audio en PAL recharge la capture après Stop dans le lecteur Philips. « Loading Failed » se produit en pleine lecture. La restauration pendant les lectures actives reste à valider.

## Fin des transferts du lecteur et du CDIC

Le lecteur bloque le lancement d’une nouvelle lecture du cache ou d’un nouveau secteur dès la demande de pause. Il acquitte la pause après avoir traité la réponse de l’hôte et livré les 1 284 mots du secteur en cours. Le banc simule l’hôte Pocket, contrôle le contenu du secteur et de son sous-canal Q, puis vérifie que la reprise livre le secteur suivant. [Banc du lecteur](../../sim/cdi_pocket_disc_tb.sv)

Le CDIC signale que son DMA est au repos après la fin du transfert et la libération du bus. Le banc arme le DMA par le registre du CDIC, retarde l’octroi du bus, transfère deux mots puis relit ces mots et l’adresse finale. L’arbitre du 68070 est simulé. [Banc du CDIC](../../sim/cdi_pocket_savestate_cdic_tb.sv)

Le même banc vérifie qu’une commande de lecture déjà écrite dans le CDIC déclenche sa demande de déplacement avant d’acquitter la pause. Il envoie un secteur Mode 1 de 1 284 mots et relit ses horodatages et un mot de données. L’acquittement final arrive au tick qui publie le tampon et l’interruption du CDIC.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -Wno-fatal --top-module cdi_pocket_disc_tb --Mdir "$cdi_sim/disc" \
  sim/cdi_pocket_disc_tb.sv src/fpga/core/cdi_pocket_disc.sv src/fpga/core/cdi_disc_path.sv \
  src/fpga/core/cdi_cue.sv src/fpga/apf/common.v
"$cdi_sim/disc/Vcdi_pocket_disc_tb"

cdi_rtl=src/fpga/cdi
verilator --binary --timing -Wno-fatal --top-module cdi_pocket_savestate_cdic_tb \
  --Mdir "$cdi_sim/cdic" -I"$cdi_rtl" sim/cdi_pocket_savestate_cdic_tb.sv \
  "$cdi_rtl/cdic.sv" "$cdi_rtl/audioplayer.sv" "$cdi_rtl/audiodecoder.sv" "$cdi_rtl/audiofifo.sv"
"$cdi_sim/cdic/Vcdi_pocket_savestate_cdic_tb"
"$cdi_sim/cdic/Vcdi_pocket_savestate_cdic_tb" +AUDIO_RESTORE
"$cdi_sim/cdic/Vcdi_pocket_savestate_cdic_tb" +CDDA_RESTORE
```

### Encodage du CDIC et de l’audio

Le port d’état du CDIC est accessible une fois le DMA relâché, la dernière commande traitée et le dernier secteur publié. Pendant l’arrêt, la lecture et l’écriture de la RAM passent par le port normalement utilisé par le CPU. Le résultat de la lecture audio acquittée avant l’arrêt est sauvegardé et présenté au décodeur au premier cycle de reprise. Les files gauche et droite conservent aussi l’échantillon déjà présenté à leur sortie. [CDIC](../../src/fpga/cdi/cdic.sv) · [Files audio](../../src/fpga/cdi/audiofifo.sv)

| Adresses du port, en mots | Contenu |
| --- | --- |
| `0x0000–0x1FFF` | RAM du CDIC, un mot de 16 bits par adresse dans les bits de poids faible |
| `0x2000–0x200C` | Registres CDIC, secteur et tampon actifs, horodatages, filtres, publication des interruptions et mot RAM en attente côté audio |
| `0x2100–0x2102` | Adresse de lecture audio, phase de sortie, strobes et dernières valeurs PCM |
| `0x2108–0x210E` | Mode et phase du décodeur, positions et compteurs du groupe XA, accumulateur et historique des filtres |
| `0x2120–0x215F`, `0x2180–0x21BF` | 64 mots PCM de chaque file, un échantillon signé de 16 bits par adresse |
| `0x2160–0x2161`, `0x21C0–0x21C1` | Indices des files, taille utile et échantillons déjà présentés |

Les lectures de RAM et des échantillons des files prennent un cycle. La synthèse isolée réutilise la RAM à deux ports de 16 Kio et les deux files de 64 × 16 bits. Elle compte 133 120 bits de mémoire de bloc. Le banc capture en cours de lecture, effectue un reset et écrase les 8 192 mots de RAM avant leur restauration. En XA stéréo et en CD-DA, les échantillons, les lectures audio et la publication du secteur suivant concordent sur 5 200 cycles. Le port d’état est validé en simulation avant raccordement au transfert réel. [Banc CDIC](../../sim/cdi_pocket_savestate_cdic_tb.sv)

### Encodage de l’état du lecteur de disque

Le port d’état s’ouvre entre deux secteurs, une fois la pause acquittée et l’empreinte du disque disponible. La restauration exige que le SHA-256 sauvegardé corresponde à celui du média actif. Le lecteur reprend la table des pistes du média monté. La sélection d’un autre disque ou le remplacement du fichier associé au CUE annule toute session d’accès en cours, même si la taille du fichier est identique. [Lecteur](../../src/fpga/core/cdi_pocket_disc.sv)

| Adresses du port, en mots de 32 bits | Contenu |
| --- | --- |
| `0x0000–0x1FFF` | Deux banques de cache de 4 096 mots chacune |
| `0x2000` | Prochain secteur logique, lecture active, mode TOC et attente avant une nouvelle tentative après erreur |
| `0x2001` | Prochaine trame de la table des pistes, entrée courante et nombre de répétitions |
| `0x2002–0x2003` | Piste, secteur dans le fichier, temps relatif, position par rapport à `INDEX 01` et indicateur de pause synthétique |
| `0x2004–0x2005` | Numéro du groupe de secteurs et bit de validité de chaque banque |

Le cache se lit en un cycle. Chaque écriture de restauration attend l’acquittement du port APF. Elle invalide sa banque jusqu’à la restauration du numéro de groupe et du bit de validité, à écrire en dernier. Quartus conserve les 32 Kio dans une RAM de 8 192 × 32 bits avec un port de lecture et un port d’écriture. L’analyse et l’élaboration du diagnostic complet réussissent.

Le test `+MEDIA_SNAPSHOT` remonte le même disque, modifie la position et écrase les deux banques avant de les restaurer. Il contrôle le secteur suivant, le sous-canal Q et son CRC, ainsi que la reprise de la table des pistes en CUE/BIN et en CDIP. Le premier secteur restauré est servi depuis le cache. Le port est exercé en simulation et reste à relier au transfert de fichier APF. [Commande du banc](#identités-calculées-par-le-cœur) · [Banc du lecteur](../../sim/cdi_pocket_disc_tb.sv)

## Pause sur le bus du SCC68070

Le SCC68070 laisse aboutir une lecture ou une écriture présentée au bus avant de bloquer le TG68K. Il masque ensuite les signaux de sélection des périphériques externes et internes, ainsi que l’acquittement d’interruption. L’arbitre DMA reste actif. Le [banc mixte GHDL et Verilator](../../sim/cdi_pocket_savestate_scc68070_tb.sv) utilise le TG68K, le SCC68070 et le CDIC du projet avec une mémoire à réponse différée. Il demande la pause pendant une lecture, une écriture et l’écriture qui déclenche un DMA. Le CDIC transfère deux mots pendant la pause dans ce dernier scénario. Après chaque reprise, les 90 accès comparés concordent avec l’exécution continue, y compris avec l’horloge directe du TG68K utilisée par Quartus.

Le séquenceur utilise les acquittements du SCC68070 et du CDIC dans ce banc. Les acquittements du lecteur, de la vidéo et de l’audio y sont simulés. Le cœur principal maintient la demande de pause inactive.

### Encodage des périphériques du SCC68070

Le port du SCC68070 regroupe les 56 mots du TG68K et 14 mots de périphériques, soit **280 octets**. Il accepte l’accès à l’état quand le TG68K est arrêté entre deux accès, les demandes DMA abaissées et les périphériques figés. L’acquittement d’une transaction de bus en cours intervient avant ce point. Le profil sans DVC maintient la prélecture MPEG en reset. [SCC68070](../../src/fpga/cdi/scc68070.sv)

| Mots | Contenu |
| --- | --- |
| 56 | Priorités LIR, PICR1 et PICR2, niveau d’interruption et autovecteur mémorisés |
| 57–58 | Valeur de rechargement, compteur du timer 0, préscaler et indicateur de débordement |
| 59–60 | Registres d’attente RX et TX, bits de validité, configuration UART et compteur de diagnostic |
| 61–62 | Récepteur UART, état série, synchronisation de l’entrée, mot en cours, compteurs et octet disponible |
| 63 | Émetteur UART, état série, octet en cours, compteurs, niveau de sortie et indicateur de disponibilité |
| 64–66 | Canal DMA 0, adresse, nombre de mots, statut, erreur et registres de contrôle |
| 67–69 | Canal DMA 1, mêmes champs |

Le banc capture les 70 mots avec une interruption en attente, un octet UART en train de circuler en boucle et un DMA programmé dont la demande CDIC arrive après la reprise. Il vérifie les deux octets reçus et les deux mots transférés. Après reset, chaque mot restauré est relu, puis 5 200 cycles sont comparés avec le premier essai, y compris l’IRQ, la phase du timer et les échanges sur le bus. L’accès reste exercé en simulation jusqu’au raccordement au transfert d’état de la Pocket. [Banc du SCC68070](../../sim/cdi_pocket_savestate_scc68070_tb.sv)

Depuis la racine du projet, exécuter sous Bash avec GHDL et Verilator.

```bash
cdi_sim=$(mktemp -d)
cdi_rtl=src/fpga/cdi
cdi_cpu="$cdi_rtl/tg68k"
ghdl --synth --std=08 -fsynopsys --out=verilog \
  "$cdi_cpu/TG68K_Pack.vhd" "$cdi_cpu/TG68K_ALU.vhd" "$cdi_cpu/TG68KdotC_Kernel.vhd" \
  "$cdi_cpu/tg68dotc_verilog_wrapper.vhd" -e tg68kdotc_verilog_wrapper > "$cdi_sim/tg68k.v"
verilator --binary --timing -UVERILATOR -Wno-fatal --top-module cdi_pocket_savestate_scc68070_tb \
  --Mdir "$cdi_sim/obj" -I"$cdi_rtl" sim/cdi_pocket_savestate_scc68070_tb.sv \
  src/fpga/core/cdi_savestate_pause.sv "$cdi_sim/tg68k.v" \
  "$cdi_rtl/scc68070.sv" "$cdi_rtl/cdic.sv" "$cdi_rtl/audioplayer.sv" \
  "$cdi_rtl/audiodecoder.sv" "$cdi_rtl/audiofifo.sv" "$cdi_rtl/cdi_dvc_audio_prefetch.sv" \
  "$cdi_rtl/uart_rx.v" "$cdi_rtl/uart_tx.v"
"$cdi_sim/obj/Vcdi_pocket_savestate_scc68070_tb"
```

## Pause vidéo et audio

Le MCD212 attend le retour vertical, la stabilisation du mode vidéo et la fin de la rafale SDRAM. Il fige alors le rendu et l’audio CD-i sur le même cycle. Les compteurs de balayage continuent, ainsi que la synchronisation vidéo, le rafraîchissement SDRAM et la sortie I²S. La Pocket reçoit des trames sombres et des échantillons nuls pendant l’arrêt. À la reprise, le séquenceur maintient le CPU et le lecteur en pause jusqu’au retour à la position de balayage enregistrée.

Le [banc Verilator](../../sim/cdi_pocket_savestate_av_tb.sv) demande la pause pendant une lecture vidéo, puis vérifie la reprise de la couleur affichée et la séquence CD-DA par comparaison avec une lecture continue. Il relie le MCD212 et le lecteur audio CD-i aux sorties du projet et simule la SDRAM et les cadences d’échantillonnage. Il exécute les scénarios PAL progressif et NTSC entrelacé.

Le prototype fonctionne avec le DVC désactivé. Le banc vidéo et audio utilise des cadences simulées, et le banc du contrôleur de pause vérifie la coordination avec le générateur de cadences réel.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
cdi_rtl=src/fpga/cdi
verilator --binary --timing -Wno-fatal --top-module cdi_pocket_savestate_av_tb \
  --Mdir "$cdi_sim" -I"$cdi_rtl" sim/cdi_pocket_savestate_av_tb.sv \
  src/fpga/core/{cdi_pocket_pause_control,cdi_savestate_pause}.sv \
  "$cdi_rtl"/{mcd212,video_timing,ica_dca_ctrl,display_file_reader,clut_rle,delta_yuv_decoder}.sv \
  "$cdi_rtl"/{audioplayer,audiodecoder,audiofifo}.sv \
  src/fpga/core/cdi_pocket_{video,audio}.sv src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_savestate_av_tb"
"$cdi_sim/Vcdi_pocket_savestate_av_tb" +NTSC_INTERLACED
"$cdi_sim/Vcdi_pocket_savestate_av_tb" +VIDEO_RESTORE
"$cdi_sim/Vcdi_pocket_savestate_av_tb" +VIDEO_RESTORE +NTSC_INTERLACED
```

### Encodage du MCD212

Le port d’état du MCD212 est accessible pendant l’arrêt du rendu demandé par le séquenceur. Il garde les octets de la palette dans l’ordre rouge, vert, bleu. Le transfert de palette réutilise le port A de sa RAM. La lecture de chaque entrée prend un cycle. Les deux anciennes sorties de la palette restent disponibles pour le premier cycle de rendu après la reprise. [MCD212](../../src/fpga/cdi/mcd212.sv)

| Adresses du port, en mots | Contenu |
| --- | --- |
| 0–4 | X, Y et parité du point d’arrêt, registres de commande, de mode et d’interruption |
| 5–12 | Étages de mélange, suivi de mosaïque, compteurs de pixels et sorties de la palette |
| 13–24 | Curseur, ordre et codage des plans, transparence, couleurs et valeurs initiales DYUV |
| 25–40 | Motif du curseur et commandes de région |
| 64–69 et 72–77 | Pointeurs ICA/DCA, commande en cours et progression de la rafale de chaque plan |
| 80–90 et 96–106 | Position de lecture, indices, dernier mot lu et 16 mots de chaque tampon de données vidéo |
| 112–113 | États des deux décodeurs RLE |
| 128–132 et 136–140 | Couleurs accumulées et état des deux décodeurs DYUV |
| 256–511 | Palette, une entrée RGB sur les 24 bits de poids faible de chaque mot |

Le balayage et le rafraîchissement SDRAM continuent pendant l’arrêt. Le moteur de rendu attend le mode stabilisé et le retour de la position et de la parité enregistrées avant de repartir. Avec `+VIDEO_RESTORE`, le banc charge une scène CLUT/RLE avec des listes ICA/DCA et des tampons actifs. Il capture la vidéo, réinitialise le moteur, change la palette et rétablit les mots d’état depuis un autre point du balayage. Il vérifie la palette relue et compare le rendu à la reprise sur 4 200 cycles visibles. Le port est exercé en simulation, en attendant le transfert du fichier d’état sur la Pocket. [Banc vidéo](../../sim/cdi_pocket_savestate_av_tb.sv)

La synthèse Quartus isolée avec le port d’état actif conserve une RAM palette à deux ports de 256 × 24 bits, soit 6 144 bits de mémoire de bloc. L’élaboration du diagnostic complet passe. Le placement et les marges de timing restent à vérifier avec le transfert d’état raccordé.

## Raccordement au cœur Pocket

Le [contrôleur de pause](../../src/fpga/core/cdi_pocket_pause_control.sv) transmet la demande du pont openFPGA au séquenceur. Il garde le lecteur et le 68070 en pause jusqu’à la fin de la reprise vidéo. Quand la séquence prend la SDRAM, elle y laisse passer les commandes de rafraîchissement pendant la capture. Le prochain raccordement doit transférer l’image à travers le pont APF.

Un changement de région ou de disque annule la demande. Le cœur applique la nouvelle région et la dernière sélection de disque après la reprise. Le lecteur bloque les nouvelles lectures de l’ancien disque et écarte une réponse de cache reçue pendant le changement. Les notifications du BIN associé à un CUE peuvent passer pour terminer une ouverture déjà engagée. Les bancs vérifient l’annulation pendant un accès mémoire, l’attente du rafraîchissement, une annulation avant la prise en compte de la pause et la commande APF Reset Enter. [Banc du pont et du séquenceur](../../sim/cdi_pocket_pause_control_tb.sv) · [Banc du lecteur](../../sim/cdi_pocket_disc_tb.sv)

La pause est accessible dans une compilation de diagnostic avec la macro `CDI_POCKET_PAUSE_DIAGNOSTIC=1` et le DVC désactivé. Au registre `0x14000014`, le bit 0 commande la pause, le bit 1 indique que la transition est en cours ou que le cœur est arrêté, et le bit 2 indique que le point de pause est atteint. Tant que le bit 2 est à un, `0x14000044` expose les 12 bits de poids fort de la phase CDIC, et `0x14000048` les 32 bits de poids faible. Après une annulation, attendre que le bit 1 retombe et écrire zéro avant une nouvelle demande. La version ordinaire annonce les Save States comme indisponibles.

La validation de la pause sur la Pocket et la sauvegarde des données restent à faire.

Depuis la racine du projet, exécuter sous Bash avec Verilator.

```bash
cdi_sim=$(mktemp -d)
verilator --binary --timing -DCDI_POCKET_TEST_DATATABLE -Wno-fatal -Wno-PINMISSING \
  --top-module cdi_pocket_pause_control_tb --Mdir "$cdi_sim" sim/cdi_pocket_pause_control_tb.sv \
  sim/cdi_bios_loader_tb.sv sim/cdi_pocket_nvram_tb.sv \
  src/fpga/core/{cdi_pocket_pause_control.sv,cdi_savestate_pause.sv,core_bridge_cmd.v} \
  src/fpga/cdi/{cdic_clock_gen,flag_cross_domain}.sv src/fpga/apf/common.v
"$cdi_sim/Vcdi_pocket_pause_control_tb"
```

## Pause du SLAVE et des périphériques

Le signal qui fige le rendu et l’audio suspend aussi le SLAVE, le servo, l’afficheur I²C, le pointage et les périphériques du SCC68070. Il conserve la phase du 68HC05, ses interruptions en attente, la lecture synchrone de sa RAM, les échanges SPI et les compteurs série. La date fournie par la Pocket est conservée pendant la pause. Une mise à jour reçue sur le pont est appliquée à la fin de la transition. La phase des cadences du CDIC suit la séquence décrite plus haut. [Cadences du CDIC](#phase-des-cadences-du-cdic)

Le [banc du SLAVE](../../sim/cdi_pocket_savestate_slave_tb.sv) exécute un programme synthétique sur le vrai 68HC05. Il demande une pause pendant un échange SPI et vérifie la reprise du servo, du pointage, de la RAM et du temporisateur sur 1 100 cycles comparés. Il suspend aussi une boucle UART au milieu d’un octet et vérifie sa réception. Le [banc SCC68070](../../sim/cdi_pocket_savestate_scc68070_tb.sv) vérifie que le temporisateur et les compteurs UART restent stables et que le préscaler repart de sa phase précédente.

Depuis la racine du projet, exécuter sous Bash avec GHDL et Verilator.

```bash
cdi_sim=$(mktemp -d)
cdi_rtl=src/fpga/cdi
ghdl --synth --std=08 -fsynopsys --out=verilog "$cdi_rtl/6805.vhd" -e UR6805 > "$cdi_sim/slave_cpu.v"
verilator --binary --timing -UVERILATOR -Wno-fatal --top-module cdi_pocket_savestate_slave_tb \
  --Mdir "$cdi_sim/obj" -I"$cdi_rtl" sim/cdi_pocket_savestate_slave_tb.sv "$cdi_sim/slave_cpu.v" \
  "$cdi_rtl"/{uc_68hc05,servo_hle,pointing_device,u3090mg,dual_ad7528}.sv "$cdi_rtl"/{uart_rx,uart_tx}.v
"$cdi_sim/obj/Vcdi_pocket_savestate_slave_tb"
"$cdi_sim/obj/Vcdi_pocket_savestate_slave_tb" +RESTORE
```

### Encodage du SLAVE et des périphériques

Le port d’état est cadencé par `clk30` et s’ouvre au point de pause. La RAM mutable du SLAVE passe par le port mémoire existant, à raison d’un octet par adresse. Une lecture prend un cycle et préserve le dernier octet destiné au 68HC05. Le programme du SLAVE provient du `boot1.rom` dont le CRC figure dans l’en-tête du fichier d’état. Les registres de données et de direction du port C se restaurent ensemble, car ils commandent le reset de la machine. [68HC05](../../src/fpga/cdi/6805.vhd) · [RAM et ports du SLAVE](../../src/fpga/cdi/uc_68hc05.sv)

| Adresses du port, en mots de 32 bits | Contenu |
| --- | --- |
| `0x000–0x0FF` | RAM du SLAVE, un octet dans les bits de poids faible |
| `0x100–0x103` | Registres, instruction en cours, phase du bus et interruptions du 68HC05 |
| `0x104–0x10B` | Dernière lecture RAM, phase d’horloge, ports, temporisateur, SPI et liaison série |
| `0x110–0x111` | Réponse du servo et état du tiroir, suivi de la transaction I²C de l’afficheur |
| `0x112–0x113` | Détection des fronts du bus SLAVE, propriétaire de l’IRQ 4 et derniers échantillons du mixeur |
| `0x114–0x117` | Registre à décalage de l’atténuateur, gains, phase du calcul et sorties PCM |
| `0x118–0x119` | Date RTC, 32 bits de poids faible puis 24 bits de poids fort |
| `0x11C–0x11F` | Octet série en attente, paquet de pointage, cadence, échantillon analogique et mouvement accumulé |

Le test de restauration capture une réponse SPI en cours, puis un paquet du pointeur pendant une transaction I²C. Après reset et écrasement des 256 octets de RAM et des registres, il relit les mots restaurés et compare les signaux avec une exécution continue sur 1 100 cycles. Le banc NVRAM vérifie que le second mot RTC active la date restaurée et qu’une mise à jour de la Pocket la remplace. Le port d’état reste à relier au transfert de fichier APF. [Banc du SLAVE](../../sim/cdi_pocket_savestate_slave_tb.sv) · [Banc NVRAM et RTC](../../sim/cdi_pocket_nvram_tb.sv)

La synthèse isolée dans Quartus conserve la mémoire du SLAVE dans les blocs FPGA, à raison de 8 192 × 8 bits. L’analyse et l’élaboration du diagnostic complet réussissent.
