import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../diff/diff_layout.dart';
import '../../diff/diff_models.dart';
import '../../models/label.dart';
import '../../models/review.dart';
import '../../theme/diff_theme.dart';
import '../comments/comment_card.dart';
import '../common/label_chip.dart';
import '../common/platform_keys.dart';

class FileHeaderRow extends StatelessWidget {
  const FileHeaderRow({
    super.key,
    required this.file,
    required this.collapsed,
    required this.onToggle,
    required this.commentCount,
    required this.commentsHidden,
    required this.onToggleComments,
    required this.viewed,
    required this.onViewedChanged,
    required this.onComment,
    this.commentSelected = false,
    this.hasFileComment = false,
    this.sticky = false,
  });

  final DiffFile file;
  final bool collapsed;
  final VoidCallback onToggle;
  final int commentCount;

  /// All the comments of this file are hidden.
  final bool commentsHidden;

  /// Hides / shows every comment of the file.
  final VoidCallback onToggleComments;
  final bool viewed;
  final ValueChanged<bool> onViewedChanged;

  /// Whole-file comment button pressed (selection decides ctrl semantics).
  final VoidCallback onComment;

  /// The whole file is part of the current comment selection.
  final bool commentSelected;

  /// At least one comment targets the whole file.
  final bool hasFileComment;

  /// Pinned copy drawn over the top of the list: no top spacing, with a shadow.
  final bool sticky;

  /// Height of the visible header box (the row adds [topGap] above it).
  static const double boxHeight = DiffMetrics.fileHeader - topGap;
  static const double topGap = 6;

  @override
  Widget build(BuildContext context) {
    final header = FileHeaderBar(
      file: file,
      elevation: sticky ? 2 : 0,
      onTap: onToggle,
      leading: Icon(
        collapsed ? Icons.chevron_right : Icons.expand_more,
        size: 18,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
      beforeStats: [
        if (commentCount > 0) ...[
          _HideCommentsButton(count: commentCount, hidden: commentsHidden, onTap: onToggleComments),
          const SizedBox(width: 10),
        ],
      ],
      afterStats: [
        const SizedBox(width: 8),
        _FileCommentButton(selected: commentSelected, commented: hasFileComment, onTap: onComment),
        const SizedBox(width: 6),
        _ViewedToggle(viewed: viewed, onChanged: onViewedChanged),
      ],
    );
    if (sticky) return SizedBox(height: boxHeight, child: header);
    return Padding(
      padding: const EdgeInsets.only(top: topGap),
      child: header,
    );
  }
}

/// The visual part of a file header: path, copy-path button, status badge
/// and +/− stats, with slots for the controls around them. Shared by the
/// diff ([FileHeaderRow]) and the references panel.
class FileHeaderBar extends StatelessWidget {
  const FileHeaderBar({
    super.key,
    required this.file,
    this.leading,
    this.beforeStats = const [],
    this.afterStats = const [],
    this.onTap,
    this.onDoubleTap,
    this.elevation = 0,
  });

  final DiffFile file;
  final Widget? leading;
  final List<Widget> beforeStats;
  final List<Widget> afterStats;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;
  final double elevation;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final (statusText, statusColor) = switch (file.status) {
      FileStatus.added => ('nuevo', const Color(0xFF57AB5A)),
      FileStatus.deleted => ('eliminado', const Color(0xFFE5534B)),
      FileStatus.renamed => ('renombrado', const Color(0xFFC69026)),
      FileStatus.copied => ('copiado', const Color(0xFF539BF5)),
      FileStatus.modified => ('', Colors.transparent),
    };
    return Material(
      color: t.fileHeaderBg,
      elevation: elevation,
      shape: Border(
        top: BorderSide(color: t.border),
        bottom: BorderSide(color: t.border),
      ),
      child: InkWell(
        onTap: onTap,
        onDoubleTap: onDoubleTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              if (leading != null) ...[leading!, const SizedBox(width: 6)],
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        file.displayPath,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 4),
                    CopyPathButton(path: file.path),
                    if (statusText.isNotEmpty) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          border: Border.all(color: statusColor.withValues(alpha: 0.7)),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(statusText, style: TextStyle(fontSize: 11, color: statusColor)),
                      ),
                    ],
                  ],
                ),
              ),
              ...beforeStats,
              Text(
                '+${file.additions}',
                style: const TextStyle(color: Color(0xFF57AB5A), fontSize: 12, fontWeight: FontWeight.w600),
              ),
              const SizedBox(width: 6),
              Text(
                '−${file.deletions}',
                style: const TextStyle(color: Color(0xFFE5534B), fontSize: 12, fontWeight: FontWeight.w600),
              ),
              ...afterStats,
            ],
          ),
        ),
      ),
    );
  }
}

/// Copies a file's relative path; the icon turns into a check for a moment.
class CopyPathButton extends StatefulWidget {
  const CopyPathButton({super.key, required this.path, this.size = 14});
  final String path;
  final double size;

  @override
  State<CopyPathButton> createState() => _CopyPathButtonState();
}

class _CopyPathButtonState extends State<CopyPathButton> {
  bool _copied = false;
  Timer? _reset;

  @override
  void dispose() {
    _reset?.cancel();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.path));
    if (!mounted) return;
    setState(() => _copied = true);
    _reset?.cancel();
    _reset = Timer(const Duration(milliseconds: 1200), () {
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Tooltip(
      message: _copied ? 'Ruta copiada' : 'Copiar ruta relativa',
      child: InkWell(
        onTap: _copy,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.all(4),
          child: Icon(
            _copied ? Icons.check : Icons.content_copy,
            size: widget.size,
            color: _copied ? const Color(0xFF57AB5A) : theme.colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }
}

/// Comment count of a file; hides or shows all of them.
class _HideCommentsButton extends StatelessWidget {
  const _HideCommentsButton({required this.count, required this.hidden, required this.onTap});
  final int count;
  final bool hidden;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final theme = Theme.of(context);
    final color = hidden ? theme.colorScheme.onSurfaceVariant : theme.colorScheme.primary;
    return Tooltip(
      message: hidden ? 'Mostrar los comentarios del archivo' : 'Ocultar los comentarios del archivo',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 24,
          padding: const EdgeInsets.symmetric(horizontal: 7),
          decoration: BoxDecoration(
            border: Border.all(color: t.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(hidden ? Icons.comments_disabled_outlined : Icons.comment_outlined, size: 14, color: color),
              const SizedBox(width: 4),
              Text('$count', style: TextStyle(fontSize: 12, color: color)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Header button that selects the whole file for a comment; it joins the
/// regular line selection (Ctrl+clic adds/removes it).
class _FileCommentButton extends StatelessWidget {
  const _FileCommentButton({required this.selected, required this.commented, required this.onTap});
  final bool selected;
  final bool commented;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final primary = Theme.of(context).colorScheme.primary;
    final color = selected || commented ? primary : Theme.of(context).colorScheme.onSurfaceVariant;
    return Tooltip(
      message: 'Comentar el archivo completo ($additiveClickLabel lo agrega a la selección)',
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 24,
          width: 28,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? primary.withValues(alpha: 0.18) : null,
            border: Border.all(color: selected ? primary.withValues(alpha: 0.6) : t.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(commented ? Icons.mode_comment : Icons.add_comment_outlined, size: 15, color: color),
        ),
      ),
    );
  }
}

/// GitHub-style "Visto" checkbox on the right of a file header.
class _ViewedToggle extends StatelessWidget {
  const _ViewedToggle({required this.viewed, required this.onChanged});
  final bool viewed;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final theme = Theme.of(context);
    final primary = theme.colorScheme.primary;
    return Tooltip(
      message: viewed ? 'Marcar como no visto' : 'Marcar como visto (lo colapsa)',
      child: InkWell(
        onTap: () => onChanged(!viewed),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          height: 24,
          padding: const EdgeInsets.only(left: 2, right: 8),
          decoration: BoxDecoration(
            color: viewed ? primary.withValues(alpha: 0.14) : null,
            border: Border.all(color: viewed ? primary.withValues(alpha: 0.5) : t.border),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: 22,
                height: 22,
                child: Transform.scale(
                  scale: 0.75,
                  child: Checkbox(
                    value: viewed,
                    onChanged: (v) => onChanged(v ?? false),
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                ),
              ),
              Text(
                'Visto',
                style: TextStyle(fontSize: 12, color: viewed ? primary : theme.colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class HunkRow extends StatelessWidget {
  const HunkRow({super.key, required this.hunk, required this.style});
  final DiffHunk hunk;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    return ColoredBox(
      color: t.hunkBg,
      child: Padding(
        padding: const EdgeInsets.only(left: 12),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Text(
            hunk.header,
            style: style.copyWith(color: t.hunkFg),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.clip,
          ),
        ),
      ),
    );
  }
}

class NoticeRow extends StatelessWidget {
  const NoticeRow({super.key, required this.file});
  final DiffFile file;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final msg = file.isBinary
        ? 'Archivo binario — sin vista de diff'
        : file.status == FileStatus.renamed || file.status == FileStatus.copied
        ? 'Archivo movido sin cambios de contenido'
        : 'Sin cambios de contenido (modo / permisos)';
    return ColoredBox(
      color: t.codeBg,
      child: Center(
        child: Text(msg, style: TextStyle(color: t.lineNoFg, fontSize: 12)),
      ),
    );
  }
}

class PreambleRow extends StatelessWidget {
  const PreambleRow({super.key, required this.text, required this.style});
  final String text;
  final TextStyle style;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    return Container(
      margin: const EdgeInsets.fromLTRB(0, 4, 0, 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: t.fileHeaderBg,
        border: Border.all(color: t.border),
        borderRadius: BorderRadius.circular(6),
      ),
      child: ClipRect(
        child: Text(
          text,
          style: style.copyWith(color: t.codeFg),
          maxLines: DiffMetrics.maxPreambleLines,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    );
  }
}

/// Comment card rendered inline after the last commented line. Its height
/// is computed up front by [measurer] (the diff list needs every row's
/// extent), so the whole text is shown.
class CommentRow extends StatelessWidget {
  const CommentRow({
    super.key,
    required this.comment,
    required this.labels,
    required this.summary,
    required this.onTap,
    required this.onEdit,
    required this.onDelete,
    required this.onCopy,
    required this.onCopyLocation,
    required this.onToggleDismissed,
    required this.onHide,
    required this.indent,
  });

  final ReviewComment comment;
  final List<ReviewLabel> labels;
  final String summary;

  /// Click on the card (the caller tells plain clicks from Ctrl+clicks).
  final VoidCallback onTap;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final VoidCallback onCopy;
  final VoidCallback onCopyLocation;
  final VoidCallback onToggleDismissed;
  final VoidCallback onHide;
  final double indent;

  // Vertical chrome around the text: outer padding (6+6), inner padding
  // (6+6), header row (icon 15 + 2*4 padding), gap (4).
  static const double _chrome = 12 + 12 + 23 + 4;
  static const double _minTextHeight = 13 * 1.35;
  static const TextStyle _textStyle = TextStyle(fontSize: 13, height: 1.35);

  /// Width available to the text of a card in a diff [viewWidth] wide:
  /// minus indent, right padding (12), accent bar (4) and inner padding (10+4).
  static double textWidth(double viewWidth, double indent) => (viewWidth - indent - 30).floorToDouble();

  static String _display(String text) => text.isEmpty ? '(sin texto)' : text;

  /// Returns a function giving the row extent of a comment text at a given
  /// text width, using the same style and text scaling the card renders with.
  static double Function(String text, double width) measurer(BuildContext context) {
    // The card's Material sets bodyMedium as the default text style.
    final style = (Theme.of(context).textTheme.bodyMedium ?? const TextStyle()).merge(_textStyle);
    final scaler = MediaQuery.textScalerOf(context);
    final dir = Directionality.of(context);
    return (text, width) {
      if (width <= 0) return DiffMetrics.comment;
      final tp = TextPainter(
        text: TextSpan(text: _display(text), style: style),
        textDirection: dir,
        textScaler: scaler,
      )..layout(maxWidth: width);
      final h = tp.height < _minTextHeight ? _minTextHeight : tp.height;
      tp.dispose();
      // +1 so rounding never clips the last line.
      return (_chrome + h + 1).ceilToDouble();
    };
  }

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final theme = Theme.of(context);
    final dismissed = comment.dismissed;
    final muted = theme.colorScheme.onSurfaceVariant;
    final accent = dismissed ? t.border : (labels.isEmpty ? theme.colorScheme.primary : labels.first.colorValue);
    return ColoredBox(
      color: t.codeBg,
      child: Padding(
        padding: EdgeInsets.fromLTRB(indent, 6, 12, 6),
        child: Opacity(
          opacity: dismissed ? 0.55 : 1,
          child: Material(
            color: theme.colorScheme.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(6),
              side: BorderSide(color: t.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onTap,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(width: 4, color: accent),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(10, 6, 4, 6),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 20,
                                  child: ClipRect(
                                    child: OverflowBox(
                                      alignment: Alignment.centerLeft,
                                      maxWidth: double.infinity,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        spacing: 4,
                                        children: [
                                          if (dismissed) const DismissedBadge(),
                                          for (final l in labels) LabelChip(label: l, dense: true),
                                          if (labels.isEmpty && !dismissed)
                                            Text(
                                              'sin etiquetas',
                                              style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(summary, style: TextStyle(fontSize: 11, color: theme.colorScheme.onSurfaceVariant)),
                              const SizedBox(width: 6),
                              _MiniIcon(icon: Icons.unfold_less, tip: 'Ocultar comentario', onTap: onHide),
                              _MiniIcon(icon: Icons.content_copy, tip: 'Copiar comentario', onTap: onCopy),
                              _MiniIcon(icon: Icons.link, tip: 'Copiar ruta y líneas', onTap: onCopyLocation),
                              _MiniIcon(
                                icon: dismissed ? Icons.restore : Icons.block,
                                tip: dismissed ? 'Restaurar' : 'Denegar',
                                onTap: onToggleDismissed,
                              ),
                              _MiniIcon(icon: Icons.edit_outlined, tip: 'Editar', onTap: onEdit),
                              _MiniIcon(icon: Icons.delete_outline, tip: 'Eliminar', onTap: onDelete),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Expanded(
                            child: Text(
                              _display(comment.text),
                              style: _textStyle.copyWith(
                                color: dismissed ? muted : null,
                                decoration: dismissed ? TextDecoration.lineThrough : null,
                                decorationColor: muted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Closed form of a [CommentRow]: a small pill with the comment's labels
/// (not its text) that opens it again.
class HiddenCommentRow extends StatelessWidget {
  const HiddenCommentRow({
    super.key,
    required this.comment,
    required this.labels,
    required this.indent,
    required this.onShow,
  });

  final ReviewComment comment;
  final List<ReviewLabel> labels;
  final double indent;
  final VoidCallback onShow;

  @override
  Widget build(BuildContext context) {
    final t = context.diffTheme;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final dismissed = comment.dismissed;
    final accent = dismissed ? muted : (labels.isEmpty ? theme.colorScheme.primary : labels.first.colorValue);
    return Container(
      color: t.codeBg,
      alignment: Alignment.centerLeft,
      padding: EdgeInsets.fromLTRB(indent, 3, 12, 3),
      child: Opacity(
        opacity: dismissed ? 0.55 : 1,
        child: Tooltip(
          message: 'Mostrar comentario',
          child: Material(
            color: theme.colorScheme.surface,
            shape: StadiumBorder(side: BorderSide(color: t.border)),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: onShow,
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.mode_comment, size: 11, color: accent),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        labels.isEmpty ? 'Comentario' : labels.map((l) => l.title).join(' · '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          height: 1.2,
                          color: muted,
                          decoration: dismissed ? TextDecoration.lineThrough : null,
                          decorationColor: muted,
                        ),
                      ),
                    ),
                    const SizedBox(width: 3),
                    Icon(Icons.unfold_more, size: 13, color: muted),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniIcon extends StatelessWidget {
  const _MiniIcon({required this.icon, required this.tip, required this.onTap});
  final IconData icon;
  final String tip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: tip,
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(4),
      child: Padding(
        padding: const EdgeInsets.all(4),
        child: Icon(icon, size: 15, color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}
