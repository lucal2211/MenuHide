# MenuHide

Kleine Mac-App, die Menüleisten-Symbole hinter einem Pfeil versteckt. Gebaut für **macOS 27 Golden Gate**, wo klassische Tools wie Ice oder ältere Bartender-Versionen nicht mehr funktionieren.

```
 [Immer versteckt]  ⦙  [Versteckt]  ‹  [Sichtbar]   Akku WLAN Uhr
                 Trenner          Pfeil
```

## Funktionen

- **Drei Bereiche:** Sichtbar, Versteckt, Immer versteckt
- **Drag & Drop:** ⌘ in der Menüleiste halten, Symbole zwischen die Trenner ziehen, loslassen
- **Automatisch aufklappen**, wenn der Zeiger kurz rechts in der Menüleiste ruht
- **Automatisch einklappen** nach einstellbarer Zeit (Aus / 2 / 3 / 5 / 10 / 30 s), nicht solange ein Menü einer versteckten App offen ist
- Zuordnung auch per Rechtsklick-Menü möglich
- Start beim Anmelden

| Bereich | Eingeklappt | Ausgeklappt | ⌘ gedrückt |
|---|---|---|---|
| Sichtbar | ✓ | ✓ | ✓ |
| Versteckt | – | ✓ | ✓ |
| Immer versteckt | – | – | ✓ |

## Installation

1. `MenuHide-x.y.zip` aus den [Releases](../../releases) laden und entpacken.
2. `MenuHide.app` nach **Programme** ziehen. Die App muss dort liegen, sonst versteckt macOS ihre eigenen Symbole.
3. Die App ist nicht notarisiert. Beim ersten Start: Rechtsklick → **Öffnen**, oder unter *Systemeinstellungen → Datenschutz & Sicherheit* „Dennoch öffnen“.
4. Unter *Datenschutz & Sicherheit → Bedienungshilfen* MenuHide erlauben. Nur so sieht die App, wohin du die Symbole gezogen hast.

## Bedienung

| Aktion | Wirkung |
|---|---|
| Linksklick auf ‹ | Ein-/Ausklappen |
| ⌘ halten in der Menüleiste | Alle Symbole zeigen, Symbole ziehen |
| Klick auf ⦙ | Anordnen-Modus an/aus |
| Rechtsklick | Menü: Zuordnung, Automatik, Anmeldestart, Diagnose |

## Selbst bauen

Xcode öffnen, `MenuHide.xcodeproj` laden, ⌘R. Beim ersten Start bietet die App an, sich nach „Programme“ zu kopieren.

Die App ist nur lokal signiert. Nach jedem neuen Build muss die Bedienungshilfen-Freigabe entfernt und neu erteilt werden.

## Wie es funktioniert

macOS 27 zeichnet die Menüleiste als ein einziges Fenster, daher funktioniert der alte Trick (Symbole aus dem Bild schieben) nicht mehr. MenuHide nutzt stattdessen die private Funktion hinter dem Prüfungsmodus (`MBAssessmentModeAssertion` aus `MenuBarClientCore.framework`): Die App gibt eine Liste erlaubter Apps an, macOS blendet alle anderen aus. Die Positionen der Symbole liest MenuHide über die Bedienungshilfen (`AXExtrasMenuBar`).

## Einschränkungen

- Benutzt eine **private Apple-API**. Ein macOS-Update kann sie ändern, dann meldet MenuHide das, statt abzustürzen.
- Versteckt wird pro **App**, nicht pro Symbol. Bei mehreren Symbolen einer App zählt das linke.
- Solange etwas versteckt ist, öffnet ein Klick auf die Uhr die Mitteilungszentrale nicht, und „Now Playing“ sowie Mikrofon-/Kamera-Anzeigen sind ausgeblendet.
- Symbole von Prozessen ohne Bundle-ID werden bei aktiver Sperre immer mit versteckt.
- Apples eigene Symbole (Uhr, WLAN, Akku …) bleiben immer sichtbar. Ausblenden geht über *Systemeinstellungen → Menüleiste*.

## Lizenz

MIT
