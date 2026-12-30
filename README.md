<p align="center"><img src="docs/icone.png" width="128" alt="Icône de Steam Jaquettes"></p>

<h1 align="center">Steam Jaquettes pour Mac</h1>

<p align="center"><b>Ajoute tes jeux à Steam et donne-leur de belles images : couverture, arrière-plan, logo et icône.</b></p>

<p align="center"><a href="https://github.com/TmzVQS/SteamJaquettes-Mac/releases/latest"><b>Télécharger pour Mac</b></a> · macOS 14 ou plus récent, Apple Silicon</p>

![La bibliothèque et les couvertures proposées pour un jeu](docs/couverture.png)

Quand on ajoute soi-même un jeu à Steam, il apparaît sans image, dans une case grise. Steam Jaquettes ajoute les jeux pour toi et va chercher leurs images sur [SteamGridDB](https://www.steamgriddb.com/). C'est une appli Mac native, écrite en Swift, issue de [Steam Jaquettes pour Linux](https://github.com/TmzVQS/SteamJaquettes).

*Les jeux et les images des captures sont inventés.*

## Fonctions

- **Ajouter ses jeux** : l'appli propose ceux trouvés sur le Mac, il n'y a qu'à cocher.
- **Images automatiques** : couverture, grande couverture, arrière-plan, logo et icône, pour un jeu ou pour tous.
- **Choix libre** : un clic pour prendre une autre image, ou glisser la sienne.
- **Aperçu fidèle** : le jeu se voit comme dans Steam avant même de l'ouvrir.
- **Ranger sa bibliothèque** : lancer, renommer ou retirer un jeu, sans toucher au jeu lui-même.
- **Sans risque** : la liste des jeux est copiée avant toute modification, et rien n'est écrit tant que Steam est ouvert.

## 1. Ajoute tes jeux

L'appli propose les jeux trouvés sur ton Mac : coche ceux que tu veux, corrige leur nom si besoin, et c'est fait. Tu peux aussi choisir un dossier de jeux, ou glisser une application dans la fenêtre.

<p align="center"><img src="docs/ajout.png" width="620" alt="Choisir les jeux à ajouter à Steam"></p>

## 2. Les images arrivent toutes seules

« Compléter les images » prend l'image la mieux notée pour tout ce qui manque, pour un jeu ou pour toute la bibliothèque. Une image déjà en place n'est jamais remplacée. Dans la liste, cinq points montrent d'un coup d'œil ce que chaque jeu a déjà.

| Image | Où Steam la montre |
|---|---|
| Couverture | Dans la bibliothèque |
| Grande couverture | Dans « Jeux récents » |
| Arrière-plan | En haut de la page du jeu |
| Logo | Posé sur l'arrière-plan |
| Icône | Dans la liste des jeux, à gauche |

## 3. Change ce qui ne te plaît pas

Clique sur une image pour l'utiliser : l'aperçu change aussitôt. Si ce n'est pas le bon jeu, cherche un autre nom.

![Choisir un arrière-plan](docs/arriere-plan.png)

![Choisir un logo](docs/logo.png)

Tu peux aussi glisser **tes propres images** sur l'aperçu, ou reprendre l'icône du jeu. Un clic droit dans la liste permet de **lancer, renommer ou retirer** un jeu de Steam ; le jeu lui-même n'est jamais supprimé du Mac.

## Installation

1. Télécharge `SteamJaquettes-x.y.z-macOS-arm64.zip` depuis les [Releases](https://github.com/TmzVQS/SteamJaquettes-Mac/releases/latest) et ouvre-le.
2. Glisse **Steam Jaquettes** dans **Applications**.
3. Au premier lancement, macOS bloque l'appli car elle n'est pas notarisée par Apple : ouvre **Réglages Système → Confidentialité et sécurité**, puis **Ouvrir quand même**.

Il faut macOS 14 ou plus récent et un Mac Apple Silicon (M1 et suivants).

Pour proposer des images, l'appli demande une **clé SteamGridDB**, gratuite : connecte-toi sur [steamgriddb.com](https://www.steamgriddb.com/) avec ton compte Steam, puis crée-la dans [Préférences, onglet API](https://www.steamgriddb.com/profile/preferences/api).

## Questions

### Et si Steam est ouvert ?

Steam ne lit sa liste de jeux et ses images qu'au démarrage, et réécrit la liste tant qu'il est ouvert. Tes changements attendent donc sa fermeture, et un bandeau propose **« Redémarrer Steam »**.

### Une image n'apparaît pas dans Steam ?

Quitte Steam complètement (⌘Q), puis relance-le : il ne relit les images qu'à ce moment-là.

## Ce que l'appli modifie

Tout est dans `~/Library/Application Support/Steam/userdata/<compte>/config/` :

| Fichier | Rôle |
|---|---|
| `shortcuts.vdf` | La liste des jeux ajoutés à la main |
| `grid/<id>p`, `<id>`, `<id>_hero`, `<id>_logo`, `<id>_icon` | Couverture, grande couverture, arrière-plan, logo, icône |

La liste n'est modifiée que Steam fermé, et seulement si l'appli sait la réécrire à l'identique. L'original est gardé dans `shortcuts.vdf.jaquettes-sauvegarde`, et la version d'avant le dernier changement dans `shortcuts.vdf.jaquettes-precedent`. Pour revenir en arrière, remets l'un des deux à la place de `shortcuts.vdf`, Steam fermé.

Les réglages, clé comprise, restent sur le Mac, dans `~/Library/Application Support/SteamJaquettes/`. L'appli ne contacte que SteamGridDB et GitHub (pour ses mises à jour).

## Compiler

```bash
./install.sh             # construire et installer dans /Applications
Tests/run-unit.sh        # tests
./release.sh X.Y.Z       # publier une version
```

Pour essayer sans toucher au vrai Steam : `./build.sh debug`, puis lancer l'appli de `dist/debug` avec `JAQUETTES_STEAM=<dossier>` et `JAQUETTES_CONFIG=<fichier>`.

## Licence

[GPL-3.0](LICENSE). Les images viennent de SteamGridDB et de leurs auteurs. Steam Jaquettes n'est lié ni à Valve ni à SteamGridDB. Steam est une marque de Valve Corporation.
