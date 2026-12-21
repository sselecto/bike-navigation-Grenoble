# Validation de Navigation vélo

## État vérifié de la version de finition

- Application Android v1.0.0+24 compilée en APK release et installée sur le Motorola (installation ADB confirmée). Les nouvelles finitions restent à essayer sur le téléphone; l’utilisateur avait confirmé des essais précédents avec la version antérieure.
- Firmware ESP32-S3 compilé puis flashé. L’écriture du binaire a été vérifiée par l’outil de flashage.
- La carte embarquée a été contrôlée avec `python3 maps/check_map.py` : mêmes données dans les trois emplacements, 10 298 surfaces et 268 879 voies.
- Le binaire flashé mesure 12 475 296 octets pour une partition de 12 582 912 octets; marge restante : 107 616 octets.

Ces vérifications ne remplacent pas une mesure d’autonomie ni un essai de navigation sur un trajet réel. L’extrait PBF local est bien présent. Le générateur réserve une priorité aux chemins nommés « Moucherotte » dans les ajouts locaux, mais les noms ne sont pas conservés dans le fichier binaire; il faut encore vérifier l’allée précise sur la carte rendue ou sur le terrain.

## Vérifications logicielles

Dans `app/`, lancer `flutter analyze` et `flutter test`. Compiler avec `flutter build apk --release`.

Pour le firmware, sélectionner ESP32-S3, 16 Mo de flash, PSRAM activée et la table de partitions personnalisée du projet. Compiler avant de flasher. Le binaire de l’application doit tenir dans les 12 Mio réservés par `firmware/src/partitions.csv`. Le projet ne prend pas en charge les mises à jour OTA.

Depuis la racine, `python3 maps/check_map.py` vérifie le format et l’identité des cartes embarquées dans les deux applications.

Le test de politique de veille peut être exécuté avec un compilateur C++ :

~~~sh
g++ -std=c++17 firmware/tests/screen_policy_test.cpp -o /tmp/screen-policy-test
/tmp/screen-policy-test
~~~

## Essai sur le vélo

1. Vérifier la connexion Bluetooth, puis rechercher une rue avec un numéro connu.
2. Choisir un trajet et comparer les profils. Vérifier les indications et la voix française.
3. À un endroit sûr, prendre un autre chemin et vérifier le recalcul.
4. Glisser vers la gauche sur l’écran pour voir les statistiques, puis vers la droite pour revenir à la carte.
5. Arrêter le guidage et vérifier le retour à l’attente GPS. Vérifier ensuite la veille et le réveil au toucher.
6. Tester une coupure Bluetooth puis une reconnexion. Vérifier que le trajet est retransmis.
7. Mesurer l’autonomie réelle et comparer le pourcentage de batterie sur plusieurs niveaux de charge.

Le pourcentage de batterie est une estimation par tension. La détection fiable de la charge nécessite un signal matériel supplémentaire sur cette carte. La carte et les services de calcul dépendent des données OpenStreetMap disponibles.
