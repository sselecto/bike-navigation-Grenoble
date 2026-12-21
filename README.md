<div align="center">

<img src="app/assets/branding/app_icon_1024.png" alt="Logo Navigation vélo" width="132" />

# Navigation vélo — Grenoble

### Un guidage cyclable qui relie le téléphone à un écran rond fixé au vélo.

**Application Android · carte locale · écran ESP32-S3 · projet DIY open source**

[![Branche Grenoble](https://img.shields.io/badge/branche-main--Grenoble-12b8bb?style=for-the-badge)](https://github.com/sselecto/bike-navigation-France/tree/main-Grenoble)
[![Flutter](https://img.shields.io/badge/Flutter-Android-1689d5?style=for-the-badge&logo=flutter&logoColor=white)](app/)
[![ESP32-S3](https://img.shields.io/badge/Écran-ESP32--S3-20232a?style=for-the-badge)](firmware/)
[![Carte](https://img.shields.io/badge/carte-Grenoble%20%2B%20environs-38a169?style=for-the-badge)](maps/)

</div>

---

## Le projet en une minute

Navigation vélo est un projet de navigation DIY composé de deux appareils : le téléphone Android prépare et suit le trajet; l’écran rond Waveshare affiche la carte, la position et les indications de direction au guidon. Le téléphone et l’écran échangent les données en Bluetooth Low Energy.

Le dépôt présenté ici est **la version Grenoble**. La carte est centrée sur Grenoble et couvre aussi une grande partie des environs, avec les axes cartographiés, des chemins, des espaces verts, des cours d’eau et les itinéraires cyclables présents dans OpenStreetMap.

> Le projet est un remix de [Bike Navigation de Matthew Pidden](https://github.com/mattpidden/bike-navigation). Cette adaptation conserve les crédits, la licence et l’origine du projet; elle n’est ni publiée ni maintenue par Matthew Pidden.

## Aperçu visuel

| L’écran du vélo, photographié en fonctionnement | Carte réellement embarquée |
|:---:|:---:|
| <img src="docs/images/esp32-grenoble-en-fonction.jpg" alt="Écran ESP32 affichant la carte sur une photo du téléphone" width="390" /> | <img src="docs/images/carte-grenoble-embarquee.png" alt="Rendu de la carte Grenoble depuis les données embarquées" width="640" /> |
| Photo prise sur le téléphone, recadrée et légèrement éclaircie. L’écran affiche la carte et « ATTENTE GPS… ». | Rendu des données contenues dans `maps/map.bin`; ce n’est pas une capture de l’application Android ni une carte en ligne. |

Le rendu de carte est tiré des données livrées avec le firmware. Il donne une vue d’ensemble dense; sur le petit écran, la carte se consulte à des niveaux de zoom réglables.

## Ce que le système fait

### Sur le téléphone Android

- Recherche d’une destination par adresse, nom de rue et numéro lorsque le service de géocodage trouve l’adresse.
- Calcul d’itinéraires cyclables sans clé API commerciale, à partir de services publics OpenStreetMap et BRouter. Une connexion Internet est nécessaire pour la recherche et le calcul.
- Cinq profils de trajet : **rapide**, **faible trafic**, **voies cyclables**, **sans escaliers** et **balade**.
- Suivi GPS du trajet, distance parcourue, durée et heure d’arrivée estimée.
- Recalcul du trajet lorsque le cycliste s’éloigne de l’itinéraire prévu.
- Guidage vocal français par le moteur de synthèse vocale Android.
- Recherche, choix du trajet et transfert des indications vers l’écran par Bluetooth Low Energy.
- Commandes multimédia (titre, artiste, lecture/pause, précédent, suivant et volume) avec les lecteurs Android qui publient une session média compatible.
- Réception des aperçus de SMS et WhatsApp par l’accès spécial aux notifications Android; historique récent visible sur l’écran du vélo.
- Réglage du délai avant extinction du rétroéclairage de l’écran du vélo : **5, 10, 15, 20, 30 ou 40 secondes**.

### Sur l’écran du vélo

- Carte circulaire dessinée localement depuis les données embarquées; l’écran n’a pas de GPS intégré.
- Position et orientation transmises par le téléphone.
- Flèche de direction permanente pendant le guidage et grande indication à l’approche d’un virage. L’indication rapprochée reste affichée jusqu’à environ 10 secondes; son seuil peut être réglé depuis l’écran.
- Pages Carte, Trajet, Réglages, Messages et Musique, accessibles par gestes.
- Veille du rétroéclairage après le délai choisi, avec réveil tactile. L’ESP32 et le Bluetooth restent actifs.
- Indication de batterie en pourcentage estimé depuis la tension. Ce n’est pas une mesure de charge précise et l’écran n’indique pas de façon fiable si la batterie est en train de charger.

## La carte de Grenoble

La carte incluse couvre environ **125 × 115 km autour de Grenoble**. Selon le lieu, elle s’étend vers Voiron, Crolles, Vif, le Vercors et la Chartreuse. Elle réunit plusieurs types de données :

- routes principales et secondaires;
- rues résidentielles et voies locales;
- pistes cyclables, chemins et pistes répertoriés;
- itinéraires cyclables cartographiés, mis en évidence en cyan;
- parcs, bois et espaces de loisirs;
- rivières, canaux et surfaces d’eau.

Le détail maximal n’est pas uniforme sur toute la zone : les chemins piétons, voies de service et escaliers supplémentaires ont été sélectionnés avec une priorité locale autour de Grenoble afin de respecter la mémoire disponible. Une voie absente ou mal classée dans les données OpenStreetMap ne peut pas être reconstituée par le firmware. Les profils et itinéraires dépendent aussi du graphe routier de BRouter.

### Taille et mémoire

| Élément | Valeur actuelle |
|---|---:|
| Fichier de carte (`map.bin`) | 11 743 085 octets (environ 11,2 Mio) |
| Surfaces cartographiques | 10 298 |
| Voies cartographiques | 268 879 |
| Partition firmware réservée | 12 582 912 octets (12 Mio) |
| Firmware compilé de référence | 12 475 296 octets |
| Marge firmware de référence | 107 616 octets |

La partition de 12 Mio est proche de sa limite : chaque modification du firmware doit être recompilée et sa taille vérifiée avant tout flash. Cette marge concerne le binaire du firmware; le fichier source texte `firmware/src/map_data.h` est plus volumineux et n’est pas stocké tel quel dans la flash. La carte binaire est également livrée dans l’application et le dossier `maps/`.

## Évolution envisagée : carte externe microSD

Une carte microSD pourrait accueillir une carte Grenoble plus grande sans inclure tous ses octets dans le binaire du firmware. Le breakout Adafruit **ADA4682** est un exemple à étudier. Cette fonction n’est pas encore câblée ni implémentée : l’écran utilise aujourd’hui sa carte intégrée.

Le projet propose d’abord une liaison SPI en 3,3 V, un lecteur sur des GPIO libres du connecteur Waveshare et un nouvel onglet « Carte externe » pour afficher la détection, l’état de lecture et la carte sélectionnée. Le firmware devra aussi remplacer la lecture directe de `MAP_DATA` par une interface capable de lire depuis la flash ou un fichier microSD, avec retour automatique à la carte interne en cas d’erreur. Le choix des broches doit attendre la vérification du schéma de la révision exacte de la carte.

Le matériel nécessaire, le câblage à vérifier, les changements de firmware et les essais à faire sont détaillés dans [la fiche d’intégration microSD](docs/carte-externe-microsd.md).

## Matériel

- **Carte écran :** [Waveshare ESP32-S3-Touch-LCD-1.28](https://www.waveshare.com/esp32-s3-touch-lcd-1.28.htm)
- **Processeur :** ESP32-S3
- **Écran :** LCD rond 1,28 pouce, 240 × 240 pixels, tactile
- **Mémoire configurée :** flash 16 Mo, PSRAM activée
- **Liaison téléphone-écran :** Bluetooth Low Energy
- **Position GPS :** fournie par le téléphone
- **Énergie :** batterie compatible avec la carte Waveshare; le rétroéclairage peut s’éteindre pendant une pause
- **Boîtier/support :** modèles STL et fichiers de conception dans [`cad/`](cad/)

## Installer et lancer l’application

### Prérequis

- Un ordinateur avec Flutter installé et configuré pour Android.
- Android SDK et outils de plateforme (ADB) installés.
- Un téléphone Android. L’application n’est pas préinstallée par ce dépôt : il faut la compiler et l’installer.

### Depuis le code source

~~~sh
cd app
flutter pub get
flutter run
~~~

Autoriser la localisation et le Bluetooth lorsqu’Android le demande. Pour compiler un APK de diffusion :

~~~sh
flutter build apk --release
~~~

L’APK est créé sous `app/build/app/outputs/flutter-apk/app-release.apk`.

### Autorisations et services

La localisation sert au suivi GPS et au guidage. Android peut demander séparément l’autorisation Bluetooth à proximité. L’accès aux notifications est une autorisation spéciale activée dans les réglages Android; elle sert à transmettre les aperçus des SMS et WhatsApp et à lire les sessions média compatibles. Sans elle, les messages et certaines commandes média ne sont pas disponibles.

La recherche d’adresse utilise Nominatim et le calcul d’itinéraire BRouter. Ces services publics peuvent être ralentis ou indisponibles. L’application ne contient pas de clé Google Maps payante.

## Compiler le firmware ESP32

1. Installer Arduino IDE, le cœur de cartes **esp32** par Espressif et la bibliothèque **TFT_eSPI**.
2. Configurer TFT_eSPI avec [`Setup207_GC9A01.h`](firmware/libaries/TFT_eSPI_Setups/Setup207_GC9A01.h).
3. Choisir **ESP32S3 Dev Module**, activer la PSRAM et configurer la flash à **16 Mo**.
4. Utiliser la table de partitions [`firmware/src/partitions.csv`](firmware/src/partitions.csv), qui réserve 12 Mio à l’application et ne permet pas la mise à jour OTA.
5. Compiler [`firmware/src/src.ino`](firmware/src/src.ino). Vérifier que le fichier binaire tient dans les 12 Mio avant le flash.

Le firmware utilise la carte générée dans `firmware/src/map_data.h`. La génération de carte ci-dessous met à jour ce fichier ainsi que les copies destinées à l’application.

## Régénérer la carte

Les fichiers cartographiques prêts à l’emploi sont déjà inclus. Pour reconstruire la carte à partir d’un extrait OpenStreetMap plus récent :

1. Télécharger un extrait régional auprès de [BBBike](https://download.bbbike.org/osm/).
2. Le placer dans `maps/grenoble_region.osm.pbf` (le gros extrait source n’est pas versionné dans Git).
3. Installer Node.js 20 ou plus récent.
4. À la racine du dépôt, exécuter :

   ~~~sh
   node maps/build_grenoble_map.mjs
   ~~~

Le script génère les données cartographiques de `maps/`, `app/assets/` et `firmware/src/`. Le format binaire et les classes sont décrits dans [`maps/map_format.py`](maps/map_format.py). Pour vérifier que les copies sont valides et identiques :

~~~sh
python3 maps/check_map.py
~~~

## Tester et vérifier

La checklist détaillée est dans [`docs/validation.md`](docs/validation.md). Elle distingue la compilation, l’installation et les essais réels. Les vérifications déjà consignées sont :

- application Android **v1.0.0+24** compilée et installée sur le Motorola;
- firmware compilé et flashé sur la carte Waveshare;
- données cartographiques présentes dans les trois emplacements et contrôle de format réussi;
- connexion Bluetooth et flash vérifiés.

Ces points ne signifient pas que chaque finition a déjà été essayée en conditions réelles. Restent notamment à confirmer sur le vélo : le recalcul en changeant de chemin, la recherche de plusieurs types d’adresses, la veille/réactivation tactile dans chaque délai, les notifications, les commandes musique selon le lecteur, et l’autonomie réelle. Vérifier tout trajet et rester attentif à la circulation.

## Organisation du dépôt

| Dossier | Contenu |
|---|---|
| [`app/`](app/) | Application Flutter Android, ressources, logo, carte intégrée et outils de simulation |
| [`firmware/`](firmware/) | Programme Arduino pour ESP32-S3, rendu d’écran et données embarquées |
| [`maps/`](maps/) | Générateur, format, carte binaire et contrôle des données |
| [`cad/`](cad/) | Modèles 3D du boîtier et de la fixation |
| [`docs/`](docs/) | Validation, simulation et visuels du projet |

## Limites à connaître

- Le projet est un prototype DIY, pas un appareil de navigation certifié.
- Les données OpenStreetMap et les itinéraires peuvent être incomplets, modifiés ou incorrects.
- La recherche et le calcul d’itinéraire nécessitent Internet; l’affichage de la carte locale ne dépend pas d’un chargement de tuiles en ligne.
- Le téléphone fournit le GPS; sans téléphone relié, l’écran ne peut pas suivre la position.
- Le pourcentage de batterie est une estimation par tension. La détection de charge nécessite un signal matériel supplémentaire.
- Les noms et aperçus de message dépendent de ce qu’Android expose dans la notification; l’application ne peut pas afficher le contenu masqué par Android ou l’application de messagerie.
- Les fonctions multimédia dépendent des commandes annoncées par le lecteur Android. Deezer ou un autre service peut limiter certaines commandes selon sa session.
- Le firmware ne peut pas être mis à jour par OTA avec la partition actuelle; le flash se fait par USB.
- La grosse marge de flash est faible : vérifier chaque binaire avant de le téléverser.

## Crédits, licence et données cartographiques

Ce projet adapte [Bike Navigation — Matthew Pidden](https://github.com/mattpidden/bike-navigation). Les crédits et la licence MIT du projet d’origine sont conservés dans [`LICENSE`](LICENSE). Le matériel de conception repris du projet de départ reste attribué à ses auteurs.

Les données dérivées d’OpenStreetMap sont © les contributeurs OpenStreetMap et sont distribuées sous licence [ODbL](https://www.openstreetmap.org/copyright). Les extraits sont fournis par [BBBike](https://download.bbbike.org/osm/). Pour la carte et la recherche, respecter les conditions d’utilisation et le débit des services publics utilisés.

## Simulation

Une simulation de navigation (positions fictives, sans appareil connecté) est disponible dans [`docs/navigation-simulation.html`](docs/navigation-simulation.html). Elle illustre un trajet normal et un détour avec recalcul; ce n’est pas un simulateur GPS certifié.

---

<div align="center">

**Projet amateur — Grenoble · vélo · cartographie libre**

</div>
