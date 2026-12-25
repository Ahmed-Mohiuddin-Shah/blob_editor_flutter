/// Classic meme display face (OFL), bundled so text looks the same offline, on the web and on the server.
const String memeFont = 'Anton';

/// Baseline below the text's centre, in em. Same number as `blob-editor` (TS).
const double memeFontBaseline = 0.2814;

bool isMemeFont(String font) => font == memeFont || font == 'Impact';
