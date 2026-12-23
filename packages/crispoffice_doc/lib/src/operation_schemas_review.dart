/// Schemas of the search, review, citation and document operations.
library;

const _str = {'type': 'string'};
const _bool = {'type': 'boolean'};
const _index = {'type': 'integer', 'minimum': 0};

const _matchSchema = {
  'type': 'object',
  'additionalProperties': false,
  'description':
      'Formatting every matched character must have. List what is in use '
      'with `find` without a search text.',
  'properties': {
    'bold': _bool,
    'italic': _bool,
    'underline': _bool,
    'strike': _bool,
    'font': _str,
    'size': {'type': 'number', 'description': 'Points.'},
    'color': {'type': 'string', 'description': 'Six-digit RGB hex.'},
    'highlight': {'type': 'string', 'description': 'Six-digit RGB hex.'},
    'style': {'type': 'string', 'description': 'Character style id or name.'},
    'paragraphStyle': {
      'type': 'string',
      'description': 'Paragraph style id or name.',
    },
    'heading': {
      'type': ['integer', 'boolean'],
      'description': 'Heading level, or true for any heading.',
    },
  },
};

const _scope = {
  'type': 'string',
  'enum': ['body', 'notes', 'headers', 'comments', 'all'],
};

const _citationItems = {
  'type': 'array',
  'minItems': 1,
  'description':
      'Zotero citation items: {"uris": ["http://zotero.org/users/…/items/KEY"], '
      '"itemData": {CSL-JSON}, "locator", "label", "prefix", "suffix", '
      '"suppress-author", "author-only"}, or a native item with "id".',
  'items': {'type': 'object'},
};

const _zoteroStyle = {
  'type': 'string',
  'description':
      'CSL style id (e.g. apa) for a document without Zotero citations yet; '
      'existing Zotero document preferences are kept.',
};

const _zoteroLocale = {
  'type': 'string',
  'description': 'CSL locale such as en-US, with style.',
};

/// `{format: {operation: {description, params}}}` for the operations above.
const reviewOperationSchemas = <String, Map<String, Object?>>{
  'findReplace': {
    'description':
        'Find text (literal or regex, optionally only where it has given '
        'formatting) and replace it, format it, or both. Matches never split '
        'fields or note marks. Regex replacements may use \$1…\$9.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['find'],
      'properties': {
        'find': _str,
        'replace': _str,
        'regex': _bool,
        'matchCase': _bool,
        'wholeWord': _bool,
        'scope': _scope,
        'match': _matchSchema,
        'format': {
          'type': 'object',
          'description':
              'runFormat arguments to apply to each (replaced) match, e.g. '
              '{"bold": true, "highlight": "FFFF00"}.',
        },
        'limit': {'type': 'integer', 'minimum': 1, 'maximum': 100000},
      },
    },
  },
  'fillPlaceholders': {
    'description':
        'Replace {{name}} placeholders everywhere with values. Fails when a '
        'placeholder has no value unless allowMissing is true.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['data'],
      'properties': {
        'data': {
          'type': 'object',
          'additionalProperties': {
            'type': ['string', 'number', 'boolean', 'null'],
          },
        },
        'open': {'type': 'string', 'default': '{{'},
        'close': {'type': 'string', 'default': '}}'},
        'allowMissing': _bool,
        'scope': _scope,
      },
    },
  },
  'replaceUnderHeading': {
    'description':
        'Replace everything between a heading and the next heading of the '
        'same or a higher level with new paragraphs.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['heading', 'paragraphs'],
      'properties': {
        'heading': {
          'type': ['integer', 'string'],
          'description': 'Body paragraph index, or the heading text.',
        },
        'paragraphs': {
          'type': 'array',
          'items': {'type': 'string'},
        },
        'style': {
          'type': 'string',
          'description': 'Paragraph style id for the new paragraphs.',
        },
      },
    },
  },
  'pageBreak': {
    'description':
        'Start a new page at an offset in a body paragraph (default: before '
        'the paragraph).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['paragraph'],
      'properties': {'paragraph': _index, 'offset': _index},
    },
  },
  'tableDelete': {
    'description': 'Delete a table (inspect tables[] index).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['table'],
      'properties': {'table': _index},
    },
  },
  'watermark': {
    'description':
        'Set a diagonal text watermark on every page, or a picture watermark '
        '(`file`: washed out, centred behind the text). An empty or null text '
        'without `file` removes both.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[],
      'properties': {
        'text': {
          'type': ['string', 'null'],
          'maxLength': 200,
        },
        'file': {
          'type': 'string',
          'description': 'PNG or JPEG picture, resolved like imageAdd.',
        },
        'width': {'type': 'number', 'description': 'Points.'},
        'height': {'type': 'number', 'description': 'Points.'},
        'washout': {'type': 'boolean', 'default': true},
      },
    },
  },
  'trackChanges': {
    'description':
        'Turn change tracking on or off. A document that tracks changes only '
        'accepts revisionAccept, revisionReject and trackChanges, so other '
        'edits are never made silently untracked.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['enabled'],
      'properties': {'enabled': _bool},
    },
  },
  'revisionAccept': {
    'description':
        'Accept one tracked change (inspect revisions[].id), or all when id '
        'is omitted.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[],
      'properties': {'id': _index},
    },
  },
  'revisionReject': {
    'description':
        'Reject one tracked change (inspect revisions[].id), or all when id '
        'is omitted.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[],
      'properties': {'id': _index},
    },
  },
  'documentProperties': {
    'description': 'Set document properties (metadata).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': <String>[],
      'properties': {
        'title': _str,
        'subject': _str,
        'creator': _str,
        'keywords': _str,
        'description': _str,
        'category': _str,
        'company': _str,
        'lastModifiedBy': _str,
      },
    },
  },
  'citationInsert': {
    'description':
        'Insert a Zotero citation field that Zotero can refresh. Give the '
        'rendered citation text (e.g. from Zotero\'s citation formatter).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['paragraph', 'items', 'text'],
      'properties': {
        'paragraph': _index,
        'offset': {
          'type': 'integer',
          'minimum': 0,
          'description': 'Defaults to the paragraph end.',
        },
        'items': _citationItems,
        'text': {'type': 'string', 'description': 'Rendered citation.'},
        'citationId': _str,
        'noteIndex': _index,
        'style': _zoteroStyle,
        'locale': _zoteroLocale,
      },
    },
  },
  'citationUpdate': {
    'description':
        'Change a Zotero citation (inspect citations[] index): its items, its '
        'rendered text, or both.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['citation', 'text'],
      'properties': {'citation': _index, 'items': _citationItems, 'text': _str},
    },
  },
  'citationDelete': {
    'description': 'Delete a Zotero citation (inspect citations[] index).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['citation'],
      'properties': {'citation': _index},
    },
  },
  'citationUnlink': {
    'description':
        'Turn a Zotero citation into plain text (inspect citations[] index).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['citation'],
      'properties': {'citation': _index},
    },
  },
  'bibliographyInsert': {
    'description':
        'Insert a Zotero bibliography field with rendered text at a block '
        'index of a section.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['text'],
      'properties': {
        'section': _index,
        'index': _index,
        'text': _str,
        'style': _zoteroStyle,
        'locale': _zoteroLocale,
      },
    },
  },
  'bibliographyUpdate': {
    'description':
        'Replace the rendered text of a Zotero bibliography (inspect '
        'bibliographies[] index).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['bibliography', 'text'],
      'properties': {'bibliography': _index, 'text': _str},
    },
  },
  'equationInsert': {
    'description':
        'Insert an equation, written in Word\'s linear (UnicodeMath) format '
        'such as "a^2+b^2=c^2", "(a+b)/c" or "\\sqrt(x)", as a native Word '
        'equation at a block index of a section.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['linear'],
      'properties': {
        'section': _index,
        'index': _index,
        'linear': _str,
        'inline': {
          'type': 'boolean',
          'description': 'Inline instead of display math.',
        },
      },
    },
  },
  'equationDelete': {
    'description': 'Delete an equation (inspect equations[] index).',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['equation'],
      'properties': {'equation': _index},
    },
  },
  'protection': {
    'description':
        'Restrict editing in Word (no password: a guard against accidental '
        'edits, not security). A protected document accepts only this step: '
        'lift it with mode none first and protect again as the last step.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['mode'],
      'properties': {
        'mode': {
          'type': 'string',
          'enum': ['readOnly', 'comments', 'forms', 'trackedChanges', 'none'],
        },
      },
    },
  },
  'mailMerge': {
    'description':
        'Repeat the document body once per record, filling {{name}} '
        'placeholders, «name» tokens and MERGEFIELD fields. Single-section '
        'documents '
        'without notes or comments. For one file per record use `doc merge`.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['records'],
      'properties': {
        'records': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 5000,
          'items': {'type': 'object'},
        },
        'separator': {
          'type': 'string',
          'enum': ['page', 'none'],
        },
        'open': _str,
        'close': _str,
        'allowMissing': _bool,
      },
    },
  },
  'contentControlText': {
    'description':
        'Fill a content control (Word form/template field) with text: by '
        'index (inspect contentControls[]), or every control with a tag '
        'and/or title (alias). The placeholder look is removed. Check boxes, '
        'pictures and groups do not take text.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['text'],
      'properties': {
        'control': _index,
        'tag': _str,
        'alias': _str,
        'text': _str,
      },
    },
  },
  'paragraphMove': {
    'description':
        'Move a paragraph before another one (`before` = paragraph count: to '
        'the end). Tracked, Word shows it as moved from/moved to; accepting '
        'keeps it at the new place, rejecting at the old.',
    'params': {
      'type': 'object',
      'additionalProperties': false,
      'required': ['paragraph', 'before'],
      'properties': {'paragraph': _index, 'before': _index},
    },
  },
};
