class Review {
  const Review({
    required this.id,
    required this.userId,
    required this.author,
    required this.comment,
    required this.rating,
    required this.createdAt,
  });

  final String id;
  final String userId;
  final String author;
  final String comment;
  final double rating;
  final DateTime createdAt;

  String get dateLabel {
    final now = DateTime.now();
    final diff = now.difference(createdAt);
    if (diff.inDays > 365) {
      return '${(diff.inDays / 365).floor()}y ago';
    } else if (diff.inDays > 30) {
      return '${(diff.inDays / 30).floor()}mo ago';
    } else if (diff.inDays > 0) {
      return '${diff.inDays}d ago';
    } else {
      return 'Today';
    }
  }

  factory Review.fromJson(Map<String, dynamic> json) {
    // Every cast here is null-tolerant on purpose. reviews.user_id and
    // reviews.rating are both nullable columns, profiles.name can be null,
    // and the profiles join is absent entirely when the review is fetched
    // without it - each of those threw a TypeError before, taking the whole
    // restaurant detail screen down with it.
    final profile = json['profiles'];
    final author = profile is Map<String, dynamic> ? profile['name'] as String? : null;

    return Review(
      id: json['id']?.toString() ?? '',
      userId: json['user_id'] as String? ?? '',
      author: (author == null || author.isEmpty) ? 'Anonymous' : author,
      comment: json['comment'] as String? ?? '',
      rating: (json['rating'] as num?)?.toDouble() ?? 0,
      createdAt: DateTime.tryParse(json['created_at'] as String? ?? '') ??
          DateTime.now(),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'user_id': userId,
      'rating': rating,
      'comment': comment,
      'created_at': createdAt.toIso8601String(),
    };
  }
}

