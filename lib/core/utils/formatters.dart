/// Projenin paylaşılan biçimlendirme yardımcıları (TR gösterimi: binlik
/// ayracı nokta, ondalık ayracı virgül). Kart view dosyalarındaki özel
/// `_formatDate` / `_formatMoney` kopyalarının ortak karşılığı — yeni kod
/// bunları kullanır, eski view'lar sırası geldikçe buraya taşınabilir.
library;
import "dart:math";

String _two(int n) => n.toString().padLeft(2, '0');

String formatDate(DateTime d) => '${_two(d.day)}.${_two(d.month)}.${d.year}';

String formatTime(DateTime d) =>
    "${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}";

String formatDateTime(DateTime d) =>
    '${formatDate(d)} · ${_two(d.hour)}:${_two(d.minute)}';

String formatMonth(DateTime d) {
  const months = [
    'Oca',
    'Şub',
    'Mar',
    'Nis',
    'May',
    'Haz',
    'Tem',
    'Ağu',
    'Eyl',
    'Eki',
    'Kas',
    'Ara',
  ];
  return '${months[d.month - 1]} ${d.year}';
}

String formatInt(int value) => formatMoney(value.toDouble());

String formatMoney(double value, {int decimals = 0}) {
  final fixed = value.abs().toStringAsFixed(decimals);
  final parts = fixed.split('.');
  final digits = parts.first;
  final buffer = StringBuffer(value < 0 ? '-' : '');
  for (var i = 0; i < digits.length; i++) {
    if (i > 0 && (digits.length - i) % 3 == 0) buffer.write('.');
    buffer.write(digits[i]);
  }
  if (parts.length > 1) buffer.write(',${parts[1]}');
  return buffer.toString();
}

/// Ay sayısını "2 yıl 3 ay" biçiminde yazar.
String formatMonthDuration(int months) {
  if (months <= 0) return '1 aydan az';
  final years = months ~/ 12;
  final rest = months % 12;
  if (years == 0) return '$rest ay';
  if (rest == 0) return '$years yıl';
  return '$years yıl $rest ay';
}

/// Süreyi video/parça uzunluğu gibi "4:05" ya da "1:02:09" biçiminde yazar.
String formatClock(Duration d) {
  final seconds = d.inSeconds % 60;
  if (d.inHours > 0) {
    return '${d.inHours}:${_two(d.inMinutes % 60)}:${_two(seconds)}';
  }
  return '${d.inMinutes}:${_two(seconds)}';
}

String formatClockDuration(Duration d) {
  final hours = d.inHours;
  final minutes = d.inMinutes.remainder(60);
  final seconds = d.inSeconds.remainder(60);
  if (hours > 0) {
    return "$hours:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}";
  }
  return "$minutes:${seconds.toString().padLeft(2, '0')}";
}

String formatCompactCount(int count) {
  if (count >= 1000000) return "${(count / 1000000).toStringAsFixed(1)} Mn";
  if (count >= 1000) return "${(count / 1000).toStringAsFixed(1)} B";
  return "$count";
}

String formatTimeAgo(DateTime date) {
  final diff = DateTime.now().difference(date);
  if (diff.inDays >= 365) return "${(diff.inDays / 365).floor()} yıl önce";
  if (diff.inDays >= 30) return "${(diff.inDays / 30).floor()} ay önce";
  if (diff.inDays >= 1) return "${diff.inDays} gün önce";
  if (diff.inHours >= 1) return "${diff.inHours} saat önce";
  return "${max(1, diff.inMinutes)} dakika önce";
}

String formatRemaining(Duration d) {
  if (d.inDays >= 1) return "${d.inDays} gün";
  if (d.inHours >= 1) return "${d.inHours} saat";
  return "${d.inMinutes} dk";
}