import 'dart:math';
import 'dart:typed_data';
import 'package:fftea/fftea.dart';

/// Identical model preprocessing to the original pipeline, with overlapping
/// unnormalized log-Mel frames reused. Normalization is still per window.
class SpectrogramProcessor {
  static const int sampleRate = 16000;
  static const int nFft = 1024;
  static const int hopLength = 125;
  static const int nMels = 256;
  static const int size = 256;
  static const int nBins = nFft ~/ 2 + 1;
  final _fft = FFT(nFft);
  final _window = Float64List.fromList(
      List.generate(nFft, (i) => 0.54 - 0.46 * cos(2 * pi * i / (nFft - 1))));
  late final List<List<double>> _filters;
  late final List<int> _starts;
  late final List<int> _ends;
  int? _previousStart;
  List<List<double>> _previousFrames = [];
  int reusedFrames = 0;

  SpectrogramProcessor() {
    final melMax = 2595.0 * log(1.0 + (sampleRate / 2) / 700.0) / ln10;
    final bins = List.generate(nMels + 2, (i) {
      final mel = melMax * i / (nMels + 1);
      final hz = 700.0 * (pow(10.0, mel / 2595.0) - 1.0);
      return ((nFft + 1) * hz / sampleRate).floor();
    });
    _starts = List.generate(nMels, (i) => bins[i].clamp(0, nBins));
    _ends = List.generate(nMels, (i) => bins[i + 2].clamp(0, nBins));
    _filters = List.generate(nMels, (i) {
      final low = bins[i], center = bins[i + 1], high = bins[i + 2];
      final filter = List<double>.filled(nBins, 0);
      for (var k = low; k < center && k < nBins; k++) {
        if (k >= 0) filter[k] = (k - low) / (center - low);
      }
      for (var k = center; k < high && k < nBins; k++) {
        if (k >= 0) filter[k] = (high - k) / (high - center);
      }
      return filter;
    });
  }

  ByteBuffer? extract(List<double> audio, int startSample) {
    final melFrames = <List<double>>[];
    final previousStart = _previousStart;
    final delta = previousStart == null ? -1 : startSample - previousStart;
    final reusable = delta >= 0 && delta % hopLength == 0;
    final frameShift = reusable ? delta ~/ hopLength : 0;
    reusedFrames = 0;
    final windowed = Float64List(nFft);
    final power = Float64List(nBins);
    for (var i = 0; i <= audio.length - nFft; i += hopLength) {
      final previousIndex = frameShift + i ~/ hopLength;
      if (reusable && previousIndex < _previousFrames.length) {
        melFrames.add(_previousFrames[previousIndex]);
        reusedFrames++;
        continue;
      }
      for (var j = 0; j < nFft; j++) {
        windowed[j] = audio[i + j] * _window[j];
      }
      final spectrum = _fft.realFft(windowed);
      for (var k = 0; k < nBins; k++) {
        final re = spectrum[k].x, im = spectrum[k].y;
        power[k] = re * re + im * im;
      }
      final energies = Float64List(nMels);
      for (var m = 0; m < nMels; m++) {
        double sum = 0;
        for (var k = _starts[m]; k < _ends[m]; k++) {
          sum += _filters[m][k] * power[k];
        }
        energies[m] = sum > 1e-10 ? 10.0 * log(sum) / ln10 : -100.0;
      }
      melFrames.add(energies);
    }
    if (melFrames.isEmpty) return null;
    _previousStart = startSample;
    _previousFrames = melFrames;
    var minVal = double.infinity;
    var maxVal = double.negativeInfinity;
    for (final frame in melFrames) {
      for (final val in frame) {
        if (val < minVal) minVal = val;
        if (val > maxVal) maxVal = val;
      }
    }
    final range = maxVal - minVal;
    final image = Float32List(size * size * 3);
    for (var row = 0; row < size; row++) {
      final srcRow =
          ((size - 1 - row) * nMels / size).floor().clamp(0, nMels - 1);
      for (var col = 0; col < size; col++) {
        final srcCol = (col * melFrames.length / size)
            .floor()
            .clamp(0, melFrames.length - 1);
        final val = range > 0
            ? ((melFrames[srcCol][srcRow] - minVal) / range).clamp(0.0, 1.0)
            : 0.0;
        final offset = (row * size + col) * 3;
        image[offset] = val;
        image[offset + 1] = val;
        image[offset + 2] = val;
      }
    }
    return image.buffer;
  }
}
