import 'dart:math' as math;

class DeliveryDateOption {
  final DateTime date;
  final String label;
  final String dayLabel;
  final String dateVal;

  const DeliveryDateOption({
    required this.date,
    required this.label,
    required this.dayLabel,
    required this.dateVal,
  });
}

class DeliverySlotHelper {
  static const int openHourMinutes = 8 * 60; // 8:00 AM
  static const int closeHourMinutes = 22 * 60; // 10:00 PM

  static const List<String> futureDateSlots = [
    '8:00 AM - 11:00 AM',
    '11:00 AM - 2:00 PM',
    '2:00 PM - 5:00 PM',
    '5:00 PM - 8:00 PM',
    '8:00 PM - 10:00 PM',
  ];

  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  static const List<String> _weekdays = [
    'Mon',
    'Tue',
    'Wed',
    'Thu',
    'Fri',
    'Sat',
    'Sun',
  ];

  static String formatMinutes(int totalMinutes) {
    final int hour24 = (totalMinutes ~/ 60) % 24;
    final int minute = totalMinutes % 60;
    final String period = hour24 >= 12 ? 'PM' : 'AM';
    final int hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
    final String minStr = minute.toString().padLeft(2, '0');
    return '$hour12:$minStr $period';
  }

  /// Generates 3 upcoming local calendar date options starting from today.
  static List<DeliveryDateOption> buildDateOptions({DateTime? now}) {
    final DateTime localNow = (now ?? DateTime.now()).toLocal();
    final DateTime today = DateTime(localNow.year, localNow.month, localNow.day);

    return List.generate(3, (i) {
      final date = today.add(Duration(days: i));
      final String dayLabel = i == 0
          ? 'Today'
          : (i == 1 ? 'Tomorrow' : _weekdays[date.weekday - 1]);
      final String dateVal = '${date.day} ${_months[date.month - 1]}';
      return DeliveryDateOption(
        date: date,
        label: '$dayLabel, $dateVal',
        dayLabel: dayLabel,
        dateVal: dateVal,
      );
    });
  }

  /// Computes eligible delivery slots dynamically using local date/time.
  /// - Today: starts at least 1 hour after localNow (clamped to operating hours),
  ///   in 1-hour increments up to 10:00 PM closing time. Never returns past slots.
  /// - Future dates: preserves existing future-date schedule slots.
  static List<String> getSlotsForDate(DateTime targetDate, {DateTime? now}) {
    final DateTime localNow = (now ?? DateTime.now()).toLocal();
    final DateTime today = DateTime(localNow.year, localNow.month, localNow.day);
    final DateTime dateOnly = DateTime(targetDate.year, targetDate.month, targetDate.day);

    if (dateOnly.isBefore(today)) {
      return const [];
    }

    if (dateOnly.isAfter(today)) {
      return futureDateSlots;
    }

    final int nowMinutes = localNow.hour * 60 + localNow.minute;
    final int firstStartMinutes = math.max(openHourMinutes, nowMinutes + 60);

    final List<String> todaySlots = [];
    for (int start = firstStartMinutes; start + 60 <= closeHourMinutes; start += 60) {
      final int end = start + 60;
      todaySlots.add('${formatMinutes(start)} - ${formatMinutes(end)}');
    }
    return todaySlots;
  }

  /// Validates a stored formatted delivery slot string (e.g. "Today, 4 Dec, 10:30 AM - 11:30 AM")
  /// against the current local date and time before checkout/order submission.
  static bool isSlotStringValid(String slotString, {DateTime? now}) {
    final parts = slotString.split(', ');
    if (parts.length < 3) return false;

    final String datePart = parts[1].trim();
    final String timeRange = parts.sublist(2).join(', ').trim();

    final dateTokens = datePart.split(RegExp(r'\s+'));
    if (dateTokens.length != 2) return false;

    final int? day = int.tryParse(dateTokens[0]);
    final int monthIndex = _months.indexWhere(
      (m) => m.toLowerCase() == dateTokens[1].toLowerCase(),
    );
    if (day == null || monthIndex == -1) return false;
    final int month = monthIndex + 1;

    final DateTime localNow = (now ?? DateTime.now()).toLocal();
    final DateTime today = DateTime(localNow.year, localNow.month, localNow.day);

    // If explicitly tagged "Today", it is only valid for the current calendar date
    if (parts[0].trim().toLowerCase() == 'today' &&
        (day != localNow.day || month != localNow.month)) {
      return false;
    }

    int year = localNow.year;
    if (localNow.month == 12 && month == 1) {
      year += 1;
    } else if (localNow.month == 1 && month == 12) {
      year -= 1;
    }

    final DateTime slotDate = DateTime(year, month, day);
    if (slotDate.isBefore(today)) return false;
    if (slotDate.isAfter(today)) {
      return timeRange.contains(' - ');
    }

    // For Today: parse slot start time and ensure it has not already passed
    final startPart = timeRange.split(' - ').first.trim();
    final timeMatch = RegExp(r'^(\d{1,2}):(\d{2})\s*(AM|PM)$', caseSensitive: false)
        .firstMatch(startPart);
    if (timeMatch == null) return false;

    int hour = int.parse(timeMatch.group(1)!);
    final int minute = int.parse(timeMatch.group(2)!);
    final String period = timeMatch.group(3)!.toUpperCase();

    if (period == 'PM' && hour != 12) hour += 12;
    if (period == 'AM' && hour == 12) hour = 0;

    final DateTime slotStart = DateTime(year, month, day, hour, minute);
    final DateTime minAllowedStart = localNow.add(const Duration(minutes: 60));
    return !minAllowedStart.isAfter(slotStart);
  }
}
