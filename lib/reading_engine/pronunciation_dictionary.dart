/// Scientific pronunciation dictionary for natural offline TTS narration.
///
/// Only modifies speech synthesis input; never mutates the original PDF text.
/// Supports built-in scientific/medical/AI acronyms plus user-defined overrides.
class PronunciationDictionary {
  const PronunciationDictionary();

  static const Map<String, String> defaultTerms = {
    'EEG': 'E E G',
    'ECG': 'E C G',
    'EKG': 'E K G',
    'EMG': 'E M G',
    'EOG': 'E O G',
    'PSG': 'P S G',
    'MRI': 'M R I',
    'fMRI': 'functional M R I',
    'CT': 'C T',
    'PET': 'P E T',
    'DFT': 'D F T',
    'FFT': 'F F T',
    'STFT': 'S T F T',
    'GPU': 'G P U',
    'CPU': 'C P U',
    'TPU': 'T P U',
    'CNN': 'C N N',
    'RNN': 'R N N',
    'LSTM': 'L S T M',
    'GRU': 'G R U',
    'GAN': 'G A N',
    'LLM': 'L L M',
    'NLP': 'N L P',
    'DNA': 'D N A',
    'RNA': 'R N A',
    'mRNA': 'M R N A',
    'AI': 'A I',
    'ML': 'M L',
    'DL': 'D L',
    'ROC': 'R O C',
    'AUC': 'A U C',
    'RMSE': 'R M S E',
    'MSE': 'M S E',
    'MAE': 'M A E',
    'SNR': 'S N R',
    'PSD': 'P S D',
    'AASM': 'A A S M',
    'NREM': 'non-REM',
    'CI': 'confidence interval',
    'SD': 'standard deviation',
    'IQR': 'interquartile range',
  };

  static const Map<String, String> _abbreviationExpansions = {
    'e.g.': 'for example',
    'i.e.': 'that is',
    'et al.': 'et al',
    'vs.': 'versus',
    'Fig.': 'Figure',
    'Figs.': 'Figures',
    'Eq.': 'Equation',
    'Eqs.': 'Equations',
    'Sec.': 'Section',
    'Ref.': 'Reference',
    'approx.': 'approximately',
  };

  String apply(String input, {Map<String, String> customOverrides = const {}}) {
    if (input.trim().isEmpty) return input;
    var text = input;

    // 1. User custom pronunciation overrides take highest priority
    customOverrides.forEach((term, replacement) {
      if (term.trim().isEmpty || replacement.trim().isEmpty) return;
      final escaped = RegExp.escape(term.trim());
      text = text.replaceAll(RegExp('\\b$escaped\\b'), replacement.trim());
    });

    // 2. Common academic abbreviations
    _abbreviationExpansions.forEach((abbr, expansion) {
      final escaped = RegExp.escape(abbr);
      text = text.replaceAll(
        RegExp('(?<![A-Za-z])$escaped', caseSensitive: false),
        expansion,
      );
    });

    // 3. Built-in scientific acronyms (case-sensitive whole words so "ai" inside words is untouched)
    defaultTerms.forEach((term, spoken) {
      if (customOverrides.containsKey(term)) return;
      final escaped = RegExp.escape(term);
      text = text.replaceAll(RegExp('\\b$escaped\\b'), spoken);
    });

    return text.replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  }
}
