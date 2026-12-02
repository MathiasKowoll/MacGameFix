# Sharper pixels (optional)

The game draws everything at 960×540 and stretches it to the screen without smoothing. With Retina off, which is how CrossOver and NotProton start it, a MacBook's screen is 1512×982 to the game, and each of its pixels comes out either one or two screen pixels wide: the dithering and the edges look coarser than on a 1080p PC, where every pixel is an even two. With Retina on, each pixel is three or four, which is close to even.

| Where you play | What to change |
|---|---|
| NotProton | Put `NOTPROTON_RETINA=1` in front of `%command%` in the game's launch options in Steam. It applies to this game alone. |
| A CrossOver bottle | Turn on **Enable High Resolution** in the bottle's settings; CrossOver restarts the bottle in High Resolution Mode. It applies to everything in that bottle. |

The fix does not need it, and it changes nothing about the flickering tiles or the sound.
