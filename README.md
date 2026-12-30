# Steam Jaquettes pour Mac

**Ajoute tes jeux à Steam et donne-leur de belles images : couverture, arrière-plan, logo et icône.**

Quand on ajoute soi-même un jeu à Steam, il apparaît sans image, dans une case grise. Steam Jaquettes ajoute les jeux pour toi et va chercher leurs images sur [SteamGridDB](https://www.steamgriddb.com/). C'est la version Mac, écrite en Swift, de [Steam Jaquettes pour Linux](https://github.com/TmzVQS/SteamJaquettes).

![Steam Jaquettes](docs/apercu.png)

*(Jeux et images inventés pour la capture.)*

## Ce qu'elle fait

- **Ajouter des jeux à Steam** : l'appli propose les jeux trouvés sur le Mac, coche ceux que tu veux. Tu peux aussi choisir un dossier de jeux, ou glisser une application dans la fenêtre.
- **Trouver les images toute seule** : « Compléter les images » prend l'image la mieux notée pour tout ce qui manque, pour un jeu ou pour tous. Une image déjà en place n'est jamais remplacée.
- **Choisir toi-même** : clique sur une image proposée pour l'utiliser. Si ce n'est pas le bon jeu, cherche un autre nom.
- **Tes propres images** : glisse un fichier sur l'aperçu, ou prends l'icône du jeu.
- **Renommer, lancer ou retirer** un jeu : clic droit dans la liste. Le jeu lui-même n'est jamais supprimé du Mac.

## Installation

1. Télécharge `SteamJaquettes-x.y.z-macOS-arm64.zip` depuis les [Releases](https://github.com/TmzVQS/SteamJaquettes-Mac/releases/latest) et ouvre-le.
2. Glisse **Steam Jaquettes** dans **Applications**.
3. Au premier lancement, macOS bloque l'appli car elle n'est pas notarisée par Apple : ouvre **Réglages Système → Confidentialité et sécurité**, puis **Ouvrir quand même**.

Il faut macOS 14 ou plus récent et un Mac Apple Silicon (M1 et suivants).

Pour proposer des images, l'appli demande une **clé SteamGridDB**, gratuite : connecte-toi sur [steamgriddb.com](https://www.steamgriddb.com/) avec ton compte Steam, puis crée-la dans [Préférences, onglet API](https://www.steamgriddb.com/profile/preferences/api).

## Et si Steam est ouvert ?

Steam ne lit sa liste de jeux et ses images qu'au démarrage, et réécrit la liste tant qu'il est ouvert. Tes changements attendent donc sa fermeture, et un bandeau propose **« Redémarrer Steam »**.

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
