# Évolution envisagée : carte externe microSD

Cette page décrit une évolution possible du projet : ajouter un lecteur microSD pour stocker une carte plus grande que celle embarquée actuellement dans la flash de l’ESP32. Le module **Adafruit MicroSD SPI or SDIO Breakout, référence ADA4682** est un exemple de lecteur compatible à étudier. Un autre module peut convenir s’il expose les mêmes signaux et accepte une logique 3,3 V.

> **Ce n’est pas encore une fonction disponible.** Aucun lecteur SD n’est actuellement câblé ou géré par le firmware. L’écran fonctionne toujours avec la carte intégrée dans le programme. L’onglet « Carte externe » décrit ci-dessous est une proposition d’interface pour cette évolution.

## À quoi servirait l’onglet « Carte externe »

Une nouvelle page dans les réglages de l’écran pourrait indiquer :

- si une carte microSD est détectée;
- son état de lecture et, si le système de fichiers le permet, sa capacité disponible;
- le nom et la version de la carte de navigation trouvée;
- si la carte externe est sélectionnée ou si le firmware utilise la carte interne de secours;
- une erreur simple à comprendre si le lecteur, le fichier ou le format ne peut pas être utilisé.

La première version devrait sélectionner automatiquement la carte externe quand un fichier valide est présent, et revenir à la carte intégrée en cas d’absence ou d’erreur. Le retrait de la carte pendant la navigation devrait être signalé; il ne faut pas continuer à lire un fichier retiré.

## Matériel à prévoir

- un breakout microSD compatible **SPI** et logique **3,3 V**, comme l’ADA4682;
- une carte microSD formatée dans un système de fichiers pris en charge par la bibliothèque choisie;
- des fils courts et une fixation qui empêche le lecteur et la carte de bouger sur le vélo;
- un raccordement propre à la masse commune et à une alimentation 3,3 V dimensionnée pour les pointes de consommation du lecteur;
- au minimum quatre signaux pour SPI : `SCK/CLK`, `MISO/SO`, `MOSI/SI` et `CS`; la broche `DET` du lecteur peut ajouter la détection physique de la carte.

**Attention à la tension :** ADA4682 est un module 3 V. Ne pas brancher son alimentation ou ses entrées logiques sur 5 V ni directement sur la batterie LiPo. Vérifier le schéma et la révision de la carte Waveshare avant le câblage. Les broches utilisées par l’écran, le tactile, l’IMU, la mesure batterie et les commandes de rétroéclairage ne doivent pas être réaffectées.

La Waveshare ESP32-S3-Touch-LCD-1.28 expose des GPIO externes sur son connecteur SH1.0; la documentation cite notamment GPIO15, GPIO16, GPIO17, GPIO18, GPIO21 et GPIO33. Il faudra vérifier sur le schéma de la révision possédée quels signaux et quelle alimentation sont réellement accessibles, puis choisir quatre GPIO non utilisés par le firmware. **Le tableau de câblage final ne doit être fixé qu’après cette vérification** : ne pas souder en se basant sur une proposition générique.

## Étapes d’intégration

1. **Vérifier le module et la carte.** Confirmer le modèle et la révision de la Waveshare, le brochage du connecteur, la source 3,3 V et les GPIO encore libres. Contrôler qu’aucun signal choisi ne partage une fonction déjà active.
2. **Câbler le lecteur en SPI.** Relier masse, alimentation 3,3 V et les quatre signaux SPI; ajouter `DET` uniquement si une broche libre est disponible. Démarrer à vitesse SPI réduite, puis mesurer la stabilité avant d’augmenter la fréquence.
3. **Faire un essai matériel isolé.** Avant de modifier la navigation, vérifier l’insertion, l’initialisation de la carte, la lecture de fichiers et le retrait. Tester plusieurs cartes microSD et un redémarrage sans carte.
4. **Définir le fichier de carte.** Copier un format versionné, par exemple `grenoble.map`, sur la microSD. Ajouter une signature, une version, une taille attendue et une vérification d’intégrité pour détecter les fichiers incomplets ou incorrects.
5. **Découpler le moteur de rendu du stockage.** Aujourd’hui le firmware lit les octets de carte depuis `MAP_DATA` généré dans `firmware/src/map_data.h`. Pour la microSD, remplacer l’accès direct au tableau par une interface de lecture capable de lire à un offset depuis la flash interne ou depuis un fichier SD.
6. **Éviter de charger toute la carte en RAM.** Lire seulement les index et les portions utiles à la zone visible, avec un petit cache et des lectures séquentielles. La carte actuelle fait environ 11,7 Mo : la copier entièrement dans la RAM n’est pas une stratégie adaptée à cette carte.
7. **Ajouter l’onglet « Carte externe ».** Afficher les états carte absente, détection, lecture, carte utilisable et erreur. Permettre de choisir la source si les deux cartes sont disponibles, puis confirmer le changement avant de l’appliquer.
8. **Conserver une solution de secours.** Si l’initialisation SD ou le fichier échoue au démarrage, démarrer sur la carte déjà intégrée dans le firmware et expliquer l’état sur l’écran.
9. **Mesurer la consommation et la tenue mécanique.** Comparer l’autonomie avec/sans lecteur, contrôler le fonctionnement en vibration et vérifier que la carte ne se déconnecte pas pendant un trajet.
10. **Recompiler et contrôler la partition.** La version actuelle du firmware approche la limite de sa partition de 12 Mio. Déplacer les données de carte vers la microSD pourrait libérer beaucoup de place dans le binaire, mais le pilote SD, le système de fichiers et le nouvel écran de réglage ajoutent aussi du code. Mesurer la taille finale avant tout flash.

## SPI plutôt que SDIO pour commencer

Le breakout ADA4682 sait fonctionner en SPI et en SDIO. Pour ce prototype, **SPI est le premier choix** : quatre signaux de données/contrôle sont nécessaires et les bibliothèques Arduino pour ESP32 ont des chemins d’intégration courants. SDIO pourrait être étudié ensuite si le débit mesuré en SPI ne suffit pas; son câblage et sa configuration sont différents, et il ne faut pas réutiliser le branchement SPI tel quel.

## Ce qui restera à tester

- initialisation à froid et redémarrage avec et sans microSD;
- lecture d’une carte complète et contrôle de son intégrité;
- zoom et déplacement rapides sans blocage ou scintillement de l’écran;
- absence de conflit avec l’écran SPI, le tactile, Bluetooth et les réglages;
- retrait accidentel, carte illisible, fichier manquant et microSD pleine;
- autonomie réelle et comportement au guidon avec vibrations.

## Références matérielles

- [Guide Adafruit du breakout ADA4682](https://learn.adafruit.com/adafruit-microsd-spi-sdio) — modes SPI/SDIO et brochage.
- [Brochage Adafruit](https://learn.adafruit.com/adafruit-microsd-spi-sdio/pinouts) — alimentation 3 V, `CLK`, `SO`, `SI`, `CS` et détection.
- [Documentation Waveshare ESP32-S3-Touch-LCD-1.28](https://docs.waveshare.com/ESP32-S3-Touch-LCD-1.28) — ressources, connecteur SH1.0 et GPIO de la carte.
