# A Lobby That Holds

Project files for tutorial 02 of the Godot Co-op series by Phaix on YouTube (https://www.youtube.com/@Phaix).

A multiplayer lobby in Godot 4: player names, one list at the host, ready flags, a Start button, Leave and rejoin, a host that quits, and a check that turns a running game and a full lobby away, built on RPCs and the MultiplayerSpawner of the last tutorial.

## Steps

Every step of the video is its own folder in `steps/`, the exact state at the end of that
part. Open the project in Godot 4.7, then open `steps/<step>/main.tscn` and press F6 to run
that step. The project's main scene is the final step.

| Folder | Part of the video |
|---|---|
| `steps/step_00_start` | Starting point (the final state of the previous tutorial) |
| `steps/step_01_names_and_list` | Step 1 - Names and a list |
| `steps/step_02_ready_flags` | Step 2 - Ready flags |
| `steps/step_03_start_the_run` | Step 3 - The start of the run |
| `steps/step_04_leaving` | Step 4 - Leaving and rejoining |
| `steps/step_05_turning_joiners_away` | Step 5 - Turning joiners away |

## Controls

- To play with several windows: Debug, Customize Run Instances, Enable Multiple Instances, set the count (2 to 6), OK, then press F5.
- Type a name, then press Host in one window and Join in the others. The address field holds the host's IP address, and 127.0.0.1 is this computer. A game without a name is called Player, and a name that is taken gets a number: Player 2, Player 3.
- In the lobby, a joined game presses Ready, and Not ready takes it back. The host is always ready.
- Start is in the host's window only. It stays grey until every game is ready, then it puts every game into the room.
- Leave takes a joined game back to the menu. On the host it ends the lobby, and every other game goes back to the menu too.
- W A S D or the arrow keys walk, and so does the left stick of a gamepad.
- Click into the window to capture the mouse, then the mouse or the right stick looks around. Esc frees the mouse.
- Names and the list come in `step_01_names_and_list`, Ready in `step_02_ready_flags`, Leave in `step_04_leaving`. Start shows grey from step 2 on and starts the run from `step_03_start_the_run`.

## Tests

```sh
godot --headless --path . -s res://tests/run_tests.gd
```

## Support

Support the channel: https://ko-fi.com/phaix or https://github.com/sponsors/schemann

## License

Code and scenes: MIT (see LICENSE).
The figure and its skins: Animated Characters Protagonists by Kenney (www.kenney.nl, https://kenney.nl/assets/animated-characters-protagonists), CC0, see character/License.txt.
