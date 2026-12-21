# Vélo Grenoble — navigation à vélo

**Un remix du projet open source [Bike Navigation de Matthew Pidden](https://github.com/mattpidden/bike-navigation), adapté à Grenoble et à la France.** L’application Android calcule un itinéraire cyclable et transmet la position au petit écran fixé au vélo.

> Ce dépôt est une adaptation indépendante du projet d’origine. Il n’est pas publié ni maintenu par l’auteur d’origine.
>
> **Statut : version de finition installée.** L’application Android 1.0.0+24 est compilée et installée sur le Motorola. Le firmware actuel est compilé et flashé avec vérification. Les fonctions de la version 1.0.0+24 restent à essayer après cette mise à jour. Le pourcentage de batterie reste une estimation de tension.

## État du projet

- **Application Android :** version 1.0.0+24 compilée et installée sur le Motorola. La version précédente avait été essayée avec des recherches de destination; les nouvelles finitions et les itinéraires restent à vérifier sur le téléphone et lors de trajets réels.
- **Carte :** couverture d’environ 125 × 115 km autour de Grenoble, intégrée à l’application et au firmware.
- **Écran ESP32 :** firmware flashé sur la carte Waveshare; la connexion Bluetooth et le flash ont été vérifiés.
- **Écran :** délai d’extinction réglable depuis le téléphone (5, 10, 15, 20, 30 ou 40 secondes); toucher pour rallumer. Le trajet garde l’écran allumé.
- **Veille :** seul le rétroéclairage s’éteint. Un toucher le rallume.

Les visuels conservés dans docs/images proviennent du projet d’origine et montrent sa démonstration à Londres. Ils ne représentent pas la carte de Grenoble de cette adaptation.

## Ce que cette adaptation apporte

- Textes de l’application traduits en français.
- Carte hors ligne centrée sur Grenoble et ses environs : Voiron, Crolles, Vif, Vercors et Chartreuse.
- Grands itinéraires cyclables cartographiés dans OpenStreetMap affichés en cyan.
- Voies `path`, `track`, `cycleway`, itinéraires cyclables OSM et autres voies principales conservés sur la zone cartographiée. Les routes de service, chemins piétons et escaliers supplémentaires sont sélectionnés dans un rayon d’environ 15,5 km autour de Grenoble selon un budget mémoire. Les voies privées restent visibles et leurs droits d’accès dépendent des données du service de calcul.
- Cinq profils d’itinéraire : rapide, faible trafic, voies cyclables cartographiées, sans escaliers et balade.
- Recherche et calcul d’itinéraire sans clé API payante, avec les services publics OpenStreetMap Nominatim et BRouter.
- Extinction du rétroéclairage après le délai choisi dans les réglages du téléphone; le tactile et le Bluetooth restent actifs pour rallumer l’écran.
- Après une déconnexion Bluetooth, le trajet affiché est effacé et l’écran revient à « ATTENTE GPS… ».
- Flèche permanente pendant le trajet et indication agrandie à l’approche du virage, affichée au maximum 10 secondes. Le seuil par défaut est 30 m et peut être réglé sur l’écran. Guidage vocal Android avec le moteur de synthèse vocale du téléphone.
- Pourcentage de batterie calculé avec une courbe de tension et stabilisé par moyenne; cela reste une estimation.

Les profils cyclables dépendent des données OpenStreetMap et de BRouter : ils ne garantissent pas qu’un itinéraire évite toujours les grands axes. Le calcul d’itinéraire et la recherche d’adresses nécessitent une connexion Internet; la carte dessinée par l’écran est stockée localement.

## Onglet Trajet

Sur l’écran rond, glisser vers la gauche affiche le trajet et glisser vers la droite revient à la carte. L’onglet affiche la distance GPS parcourue pendant le guidage, le temps écoulé, l’arrivée estimée et le cumul des trajets.

Le cumul est enregistré sur le téléphone pendant le guidage et conservé entre les trajets. Les trajets antérieurs à cette fonctionnalité ne sont pas reconstitués. La distance et l’heure d’arrivée restent des estimations dépendantes du GPS et du calcul d’itinéraire.

## Réglages sur l’écran

Depuis la carte, glisser vers la gauche pour ouvrir Trajet, qui se trouve à gauche. Glisser vers la droite ouvre Réglages, du côté droit. Glisser vers le bas ouvre l’historique des messages; glisser vers le haut ouvre Musique. Un balayage d’environ 25 pixels suffit.

Les boutons Préc. et Suiv. parcourent les réglages. Les boutons − et + modifient la valeur affichée.

- Luminosité de 25 à 100 %.
- Orientation selon le trajet ou le nord.
- Zoom de la carte à 75, 150 ou 300 m.
- Grande flèche de virage à 20, 30 ou 50 m.
- Visibilité normale ou renforcée.

Les choix sont conservés dans la mémoire de l’ESP32. Le réglage de distance concerne la flèche de l’écran. La voix du téléphone conserve son seuil de 30 m.

## Notifications SMS et WhatsApp

Sur Android, ouvrir Réglages dans l’application puis toucher Autoriser les notifications. Dans les réglages Android, activer l’accès de Navigation vélo. Android demande cet accès spécial avant de laisser lire les notifications. L’application filtre ensuite le contenu aux SMS Google Messages, SMS Android et WhatsApp. Le texte n’est pas enregistré par l’application.

Quand Bluetooth est relié, l’ESP32 montre brièvement le titre et l’aperçu du message. Le bandeau reste dans la zone intérieure de l’écran rond pendant environ huit secondes. Une grande indication de virage garde la priorité d’affichage.

Glisser vers le bas sur l’écran du vélo ouvre les quatre derniers messages reçus. Un balayage ferme l’historique. Il reste seulement en mémoire vive de l’ESP32 et est effacé au redémarrage. Les messages masqués dans les notifications par Android ou WhatsApp ne peuvent pas être transmis.

## Musique

Glisser vers le haut depuis une autre page ouvre Musique. L’écran affiche le titre, l’artiste, l’état lecture/pause et le volume. Les boutons volume −/+, précédent, lecture/pause et suivant commandent Android. Cela fonctionne avec Deezer et les autres lecteurs qui publient une session média Android; la compatibilité dépend des informations et commandes fournies par chaque lecteur.

Glisser vers le bas revient à la carte. L’accès aux sessions média utilise l’autorisation d’accès aux notifications déjà accordée à Navigation vélo. Les commandes et titres ne sont pas enregistrés.

Quand l’application passe en arrière-plan, elle arrête le guidage affiché, efface le trajet sur l’ESP32 et revient à « ATTENTE GPS… ». Un service Android garde ensuite le Bluetooth actif pour les commandes musique. Android affiche une notification persistante. Si l’utilisateur force l’arrêt de l’application depuis les réglages Android, Android arrête aussi ce service; il faut rouvrir l’application pour le relancer.

Maintenir le doigt trois secondes au centre de la carte du vélo demande l’ouverture de l’assistant vocal du téléphone. Si l’application est fermée, Android affiche une action « Ouvrir l’assistant » dans la notification persistante; il faut la toucher pour ouvrir Gemini. Gemini doit être sélectionné comme assistant par défaut. Le micro et le haut-parleur restent ceux du téléphone.

## Matériel

- Écran [Waveshare ESP32-S3-Touch-LCD-1.28](https://www.waveshare.com/esp32-s3-touch-lcd-1.28.htm), avec écran rond GC9A01, flash de 16 Mo, PSRAM de 2 Mo et capteur IMU.
- Batterie LiPo compatible avec le connecteur de la carte.
- Boîtier et support de guidon imprimés en 3D, modèles dans [cad/](cad/).

L’application fournit la position GPS et l’orientation au boîtier par Bluetooth Low Energy. L’écran n’a pas son propre GPS.

## Démarrer l’application Android

1. Installer Flutter et les outils Android (Android Studio ou Android SDK).
2. Dans un terminal, ouvrir le dossier app :

   ~~~sh
   cd app
   flutter pub get
   flutter run
   ~~~

3. Autoriser l’accès à la localisation et au Bluetooth lorsqu’Android le demande.

Aucune clé Google ni fichier .env n’est nécessaire. La recherche d’adresses utilise Nominatim; les itinéraires cyclables sont fournis par BRouter. Ces services publics peuvent parfois être indisponibles.

## Compiler le firmware de l’écran

1. Installer Arduino IDE, le cœur de cartes **esp32** par Espressif et la bibliothèque **TFT_eSPI**.
2. Dans TFT_eSPI, sélectionner la configuration [Setup207_GC9A01.h](firmware/libaries/TFT_eSPI_Setups/Setup207_GC9A01.h) fournie par ce projet.
3. Sélectionner **ESP32S3 Dev Module**, activer la PSRAM et choisir **16 MB** de flash.
4. Utiliser la table de partitions [firmware/src/partitions.csv](firmware/src/partitions.csv). Elle réserve **12 Mio** à l’application et ne permet pas la mise à jour OTA.
5. Compiler [firmware/src/src.ino](firmware/src/src.ino). Vérifier que l’image est inférieure à 12 Mio avant tout flashage.

La partition du firmware réserve 12 Mio (12 582 912 octets). Sur la compilation flashée, le fichier binaire fait 12 475 296 octets; il reste donc 107 616 octets dans cette partition. Vérifier la taille après chaque compilation. Le délai de veille est envoyé par l’application en Bluetooth et enregistré sur le téléphone. Le pourcentage de batterie est une estimation par tension; la carte n’expose pas de signal de charge à un GPIO.

La carte Waveshare mesure la tension de batterie sur GPIO1, mais le brochage documenté ne relie pas l’état de charge à un GPIO du microcontrôleur. L’écran ne peut donc pas encore afficher de façon fiable « en charge »; il faudrait ajouter une liaison matérielle au signal STAT du chargeur. Voir la [documentation Waveshare](https://docs.waveshare.com/ESP32-S3-Touch-LCD-1.28) et son [schéma Rev3](https://files.waveshare.com/wiki/ESP32-S3-Touch-LCD-1.28/ESP32-S3-Touch-LCD-1.28-Sch.pdf).

## Carte de Grenoble

La carte incluse couvre environ 125 × 115 km autour de Grenoble. Le fichier fait 11 743 085 octets et conserve une simplification de 2 m pour les voies principales. Le contrôle des copies trouve 10 298 surfaces et 268 879 voies. Le firmware utilise presque toute sa partition de 12 Mio; étendre la zone avec le même détail demanderait une optimisation du stockage ou une autre organisation de la carte. Les chemins piétons, voies de service et escaliers supplémentaires sont inclus dans la zone proche de Grenoble selon le budget défini par le générateur. Les fichiers générés sont déjà inclus : maps/map.bin, app/assets/map.bin et firmware/src/map_data.h.

Pour recréer la carte avec un extrait plus récent :

1. Télécharger l’extrait PBF Rhône-Alpes depuis [BBBike](https://download.bbbike.org/osm/).
2. Le placer dans maps/grenoble_region.osm.pbf (ce gros fichier n’est pas inclus dans le dépôt).
3. Installer Node.js 20 ou plus récent.
4. Depuis la racine du dépôt, lancer node maps/build_grenoble_map.mjs.

Le script met à jour les données de carte de l’application et du firmware. Pour voir la carte dans un aperçu, installer pygame avec python -m pip install pygame puis lancer python maps/visualiser.py.

## Organisation

- app/ — application Flutter pour Android et iOS.
- firmware/ — firmware Arduino pour l’ESP32-S3 et moteur d’affichage de la carte.
- maps/ — générateur, format de carte, données déjà générées et aperçu.
- cad/ — fichiers STL du boîtier et du support.
- docs/images/ — visuels hérités du projet d’origine (démonstration à Londres).

## Crédits et licences

Le code de départ vient de [Matthew Pidden — mattpidden/bike-navigation](https://github.com/mattpidden/bike-navigation). Le projet d’origine est distribué sous licence MIT; le fichier [LICENSE](LICENSE) est conservé. La conception du boîtier et du support est créditée à Tom Pidden dans le projet d’origine.

Les données cartographiques dérivées d’OpenStreetMap sont © les contributeurs OpenStreetMap et distribuées selon l’[ODbL](https://www.openstreetmap.org/copyright). L’extrait régional est fourni par [BBBike](https://download.bbbike.org/osm/).

## Contribuer

Les contributions et signalements sont bienvenus. Avant de modifier le rendu de la carte, vérifier si le changement doit aussi être appliqué aux trois vues : firmware, aperçu Python et carte de l’application. Les détails du format binaire sont documentés dans [maps/map_format.py](maps/map_format.py).

## Sécurité et limites

Ce projet de loisir n’est pas un appareil de navigation certifié. Les cartes et itinéraires peuvent être incomplets ou incorrects. Vérifier le trajet et respecter le code de la route; ne pas suivre aveuglément les indications affichées.

## Vérifications avant la dernière sortie

La checklist [de validation](docs/validation.md) décrit les tests logiciels et les vérifications à faire sur le vélo.

## Simulation hors ligne

Ouvrir [la simulation interactive](docs/navigation-simulation.html) dans un navigateur. Elle propose un trajet normal et un détour avec recalcul sur une carte schématique.

Pour la régénérer depuis `app/`, lancer `dart tool/simulate_navigation.dart` après `flutter pub get`. La simulation utilise des positions fictives et ne pilote aucun appareil.
