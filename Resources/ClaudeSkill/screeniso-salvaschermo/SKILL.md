---
name: screeniso-salvaschermo
description: Crea, modifica o pubblica un salvaschermo per ScreenISO nel catalogo della community (repository GitHub mbilo126/screeniso-savers). Usala quando l'utente chiede di creare, fare, disegnare, cambiare o aggiornare uno screensaver o salvaschermo per ScreenISO, o di pubblicarne uno nel catalogo dei salvaschermi o nel marketplace di ScreenISO.
---

# Salvaschermo per ScreenISO

I salvaschermi della community non si scrivono nella cartella in cui ti trovi: stanno nel repository pubblico `mbilo126/screeniso-savers`. Ognuno è un bundle `.saver` nativo in Objective-C. Dopo la review e il merge della pull request, la CI lo compila e il salvaschermo compare nel pannello di ScreenISO, in "Dalla community", con il nome dell'autore.

Questa skill serve solo a portarti in quel repository. Tutto il resto (prerequisiti, regole, comandi, fork e pull request) è nel suo `CLAUDE.md`.

## 1. Trova o clona il repository

1. Cerca una copia già clonata: una cartella `screeniso-savers` in `~/Documents/Progetti`, `~/Documents`, `~/Developer` o `~/Projects` (al massimo due livelli di profondità), il cui `git remote -v` contenga `screeniso-savers`.
2. Se non c'è, chiedi all'utente dove clonarla, proponendo la cartella in cui tiene i progetti. Poi clonala con `gh repo clone mbilo126/screeniso-savers <cartella>`. Se `gh` manca o non è autenticato, `git clone https://github.com/mbilo126/screeniso-savers.git <cartella>` basta per iniziare: `gh` servirà prima della pull request e il `CLAUDE.md` dice come procurarlo.

## 2. Lavora da lì

1. Spostati in quella cartella e leggi per intero il suo `CLAUDE.md` prima di scrivere codice.
2. Segui il suo flusso, "Creare un salvaschermo" o "Aggiornare un salvaschermo", passo per passo. Se questa skill e quel file dicono cose diverse, vale il `CLAUDE.md`.
3. Prima del push e della pull request chiedi conferma all'utente: sono pubblici.
