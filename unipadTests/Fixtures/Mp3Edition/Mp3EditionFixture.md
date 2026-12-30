# MP3 edition fixture

Synthetic: 0.1 s of silence, then a decaying two-tone noise burst, 44.1 kHz stereo.
`edition-burst.mp3` was encoded from `edition-burst.wav` with
`ffmpeg -i edition-burst.wav -c:a libmp3lame -b:a 192k edition-burst.mp3`, so its LAME header
records the encoder delay and padding a decoder has to drop.
