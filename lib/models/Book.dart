import 'package:flutter/foundation.dart';

class Book {
  final String id;
  final String title;
  final String author;
  final DateTime? lastRead;
  final DateTime addedDate;
  final int isFavorite;
  final String filePath;
  final String fileType;
  final int fileSize;
  final String lastReadLocator;

  /// The cover image bytes. Empty means the book has no cover.
  final List<int> coverImageData;
  final int? totalPages;
  final int? currentPage;
  final double? progressPercent;
  final String? description;
  final String? isbn;
  final String? publisher;
  final DateTime? publishDate;
  final String? language;
  final int? readingTime;
  final String? contentHash;
  final int? converterVersion;

  Book({
    required this.id,
    required this.title,
    required this.author,
    this.lastRead,
    required this.addedDate,
    required this.isFavorite,
    required this.filePath,
    required this.fileType,
    required this.fileSize,
    required this.lastReadLocator,
    required this.coverImageData,
    this.totalPages,
    this.currentPage,
    this.progressPercent,
    this.description,
    this.isbn,
    this.publisher,
    this.publishDate,
    this.language,
    this.readingTime,
    this.contentHash,
    this.converterVersion,
  });

  factory Book.fromData(Map<String, dynamic> data) {
    return Book(
      id: data['id'] as String,
      title: data['title'] as String,
      author: data['author'] as String,
      lastRead: data['lastRead'] as DateTime?,
      addedDate: data['addedDate'] as DateTime,
      isFavorite: data['isFavorite'] as int,
      filePath: data['filePath'] as String,
      fileType: data['fileType'] as String,
      fileSize: data['fileSize'] as int,
      lastReadLocator: data['lastReadLocator'] as String,
      coverImageData: data['coverImageData'] as List<int>,
      totalPages: data['totalPages'] as int?,
      currentPage: data['currentPage'] as int?,
      progressPercent: data['progressPercent'] as double?,
      description: data['description'] as String?,
      isbn: data['isbn'] as String?,
      publisher: data['publisher'] as String?,
      publishDate: data['publishDate'] as DateTime?,
      language: data['language'] as String?,
      readingTime: data['readingTime'] as int?,
    );
  }

  /// A copy with the given fields replaced. A nullable field takes a function
  /// so it can be cleared: `copyWith(lastRead: () => null)` sets it to null,
  /// while leaving it out keeps the current value.
  Book copyWith({
    String? id,
    String? title,
    String? author,
    DateTime? Function()? lastRead,
    DateTime? addedDate,
    int? isFavorite,
    String? filePath,
    String? fileType,
    int? fileSize,
    String? lastReadLocator,
    List<int>? coverImageData,
    int? Function()? totalPages,
    int? Function()? currentPage,
    double? Function()? progressPercent,
    String? Function()? description,
    String? Function()? isbn,
    String? Function()? publisher,
    DateTime? Function()? publishDate,
    String? Function()? language,
    int? Function()? readingTime,
    String? Function()? contentHash,
    int? Function()? converterVersion,
  }) {
    return Book(
      id: id ?? this.id,
      title: title ?? this.title,
      author: author ?? this.author,
      lastRead: lastRead != null ? lastRead() : this.lastRead,
      addedDate: addedDate ?? this.addedDate,
      isFavorite: isFavorite ?? this.isFavorite,
      filePath: filePath ?? this.filePath,
      fileType: fileType ?? this.fileType,
      fileSize: fileSize ?? this.fileSize,
      lastReadLocator: lastReadLocator ?? this.lastReadLocator,
      coverImageData: coverImageData ?? this.coverImageData,
      totalPages: totalPages != null ? totalPages() : this.totalPages,
      currentPage: currentPage != null ? currentPage() : this.currentPage,
      progressPercent: progressPercent != null
          ? progressPercent()
          : this.progressPercent,
      description: description != null ? description() : this.description,
      isbn: isbn != null ? isbn() : this.isbn,
      publisher: publisher != null ? publisher() : this.publisher,
      publishDate: publishDate != null ? publishDate() : this.publishDate,
      language: language != null ? language() : this.language,
      readingTime: readingTime != null ? readingTime() : this.readingTime,
      contentHash: contentHash != null ? contentHash() : this.contentHash,
      converterVersion: converterVersion != null
          ? converterVersion()
          : this.converterVersion,
    );
  }

  @override
  String toString() {
    return 'Book(id: $id, title: $title, author: $author, lastRead: $lastRead, addedDate: $addedDate, isFavorite: $isFavorite, filePath: $filePath, fileType: $fileType, fileSize: $fileSize, lastReadLocator: $lastReadLocator, coverImageData: ${coverImageData.length} bytes, totalPages: $totalPages, currentPage: $currentPage, progressPercent: $progressPercent, description: $description, isbn: $isbn, publisher: $publisher, publishDate: $publishDate, language: $language, readingTime: $readingTime, contentHash: $contentHash, converterVersion: $converterVersion)';
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is Book &&
        other.id == id &&
        other.title == title &&
        other.author == author &&
        other.lastRead == lastRead &&
        other.addedDate == addedDate &&
        other.isFavorite == isFavorite &&
        other.filePath == filePath &&
        other.fileType == fileType &&
        other.fileSize == fileSize &&
        other.lastReadLocator == lastReadLocator &&
        listEquals(other.coverImageData, coverImageData) &&
        other.totalPages == totalPages &&
        other.currentPage == currentPage &&
        other.progressPercent == progressPercent &&
        other.description == description &&
        other.isbn == isbn &&
        other.publisher == publisher &&
        other.publishDate == publishDate &&
        other.language == language &&
        other.readingTime == readingTime &&
        other.contentHash == contentHash &&
        other.converterVersion == converterVersion;
  }

  @override
  int get hashCode {
    return Object.hashAll([
      id,
      title,
      author,
      lastRead,
      addedDate,
      isFavorite,
      filePath,
      fileType,
      fileSize,
      lastReadLocator,
      Object.hashAll(coverImageData),
      totalPages,
      currentPage,
      progressPercent,
      description,
      isbn,
      publisher,
      publishDate,
      language,
      readingTime,
      contentHash,
      converterVersion,
    ]);
  }
}
