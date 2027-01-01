# BFI – 50 films to see by age 15

Source: [Liste du BFI des 50 films à voir avant d'avoir 14 ans](https://fr.wikipedia.org/wiki/Liste_du_BFI_des_50_films_%C3%A0_voir_avant_d'avoir_14_ans) (British Film Institute, 2005), extended with the additions from the [2020 update](https://www.bfi.org.uk/lists/50-films-see-age-15).

[`bfi-50-before-14.json`](bfi-50-before-14.json) is imported by Radarr as a _StevenLu Custom_ list from
<https://raw.githubusercontent.com/auricom/home-ops/main/lists/bfi-50/bfi-50-before-14.json>
into the `[French MULTi.VO] HD Bluray + WEB` profile (original + French audio, EN/FR subtitles via Bazarr).

## Family watch plan

| Year | Age | Films                                                                                                                                                                                                                                                              |
| ---- | --- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------ |
| 2029 | 5   | Le Ballon rouge, Le Voyage dans la Lune, Mon voisin Totoro, Toy Story, Blanche-Neige et les Sept Nains, Kirikou et la Sorcière, Le Monde de Nemo, Shaun le mouton, le film                                                                                         |
| 2030 | 6   | Le Magicien d'Oz, La Belle et la Bête (1991), Le Kid, Chantons sous la pluie, Les Vacances de monsieur Hulot, The Railway Children, Les Aventures de Robin des Bois, Hansel et Gretel, Blanche-Neige et Rose-Rouge, La Belle au bois dormant, Cendrillon, Poucette |
| 2031 | 7   | E.T. l'extra-terrestre, Le Voyage de Chihiro, Être et avoir, Jason et les Argonautes, La Guerre des étoiles, Le Ballon blanc, Le Jardin secret, Le Géant de fer, Le Chant de la mer                                                                                |
| 2032 | 8   | Où est la maison de mon ami ?, King Kong, La Belle et la Bête (1946), Playtime, Princess Bride, Un jour aux courses, Le Chien jaune de Mongolie                                                                                                                    |
| 2033 | 9   | Edward aux mains d'argent, La vie est belle, Les Aventuriers de l'arche perdue, Oliver Twist, Paï, Retour vers le futur, Le vent garde son secret                                                                                                                  |
| 2034 | 10  | Le Voleur de bicyclette, Certains l'aiment chaud, Le Chemin de la liberté, Ma vie de chien, Ma vie de Courgette, Wadjda, I Wish : Nos vœux secrets, Tomboy                                                                                                         |
| 2035 | 11  | Kes, La Nuit du chasseur, Les Quatre Cents Coups, Au revoir les enfants, Du silence et des ombres, L'Esprit de la ruche, La Complainte du sentier, À la poursuite de Ricky Baker                                                                                   |
| 2036 | 12  | Billy Elliot, Outsiders, Roméo + Juliette, Your Name., Joue-la comme Beckham, Il m'a appelée Malala, Wallay                                                                                                                                                        |
| 2037 | 13  | Fucking Åmål, La Randonnée, Persepolis                                                                                                                                                                                                                             |

Ages are a family judgement (BBFC rating, scariness, need to read subtitles, themes). To move a film, edit `age` and `watch_year` in the JSON and this table.

## Silo collection

Silo can't sync a StevenLu Custom URL, but it can follow an MDBList list. [`fill-mdblist.py`](fill-mdblist.py) copies the JSON into a public MDBList static list, in watch plan order. It needs Python 3 and an API key from the [MDBList preferences](https://mdblist.com/preferences/).

```fish
read -s -x -P 'MDBList API key: ' MDBLIST_API_KEY
python3 lists/bfi-50/fill-mdblist.py
```

Then in Silo, go to **New collection → Synced list → MDBList**, paste the list link and choose **Custom order**.

The script prints the list ID. Pass it to fill the same list again after adding films to the JSON, or after a failed run:

```fish
python3 lists/bfi-50/fill-mdblist.py LIST_ID
```

Films removed from the JSON have to be removed from the MDBList list by hand.
