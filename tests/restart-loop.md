Restart loop test (no server needed): run the image with `--env PATH=/fake:$PATH`, `-v <this folder's fake-java-restart.sh as /fake/java>` and a data volume.
Run 1 of the stand-in exits 75 after 3 s: the log shows "the server asked for a restart (exit 75): starting it again" and a second start; SIGTERM to the
entrypoint then forwards to the stand-in ("soft stop") and the container ends with 143; a stand-in that exits 75 within 2 s ends the container with 75.
