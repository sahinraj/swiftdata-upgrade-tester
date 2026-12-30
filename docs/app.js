/* Interactive controls for SwiftData Upgrade Tester GitHub Pages site.
   Zero external dependencies. All examples match repository sources. */

(function () {
  'use strict';

  /* ---------- Theme toggle ---------- */
  const themeBtn = document.getElementById('theme-toggle');
  if (themeBtn) {
    themeBtn.addEventListener('click', () => {
      const current = document.documentElement.getAttribute('data-theme');
      const next = current === 'dark' ? 'light' : 'dark';
      document.documentElement.setAttribute('data-theme', next);
      try { localStorage.setItem('sdut-theme', next); } catch (e) {}
      const meta = document.querySelector('meta[name="theme-color"]');
      if (meta) meta.setAttribute('content', next === 'dark' ? '#0f1319' : '#f7f6f2');
    });
  }

  /* ---------- Mobile nav ---------- */
  const menuBtn = document.getElementById('menu-toggle');
  const navLinks = document.getElementById('nav-links');
  if (menuBtn && navLinks) {
    menuBtn.addEventListener('click', () => {
      const open = navLinks.classList.toggle('open');
      menuBtn.setAttribute('aria-expanded', String(open));
    });
    navLinks.querySelectorAll('a').forEach((a) => {
      a.addEventListener('click', () => {
        navLinks.classList.remove('open');
        menuBtn.setAttribute('aria-expanded', 'false');
      });
    });
  }

  /* ---------- Copy buttons ---------- */
  function flashCopied(btn) {
    const prev = btn.textContent;
    btn.textContent = 'Copied';
    btn.classList.add('copied');
    window.setTimeout(() => {
      btn.textContent = prev;
      btn.classList.remove('copied');
    }, 1500);
  }

  document.querySelectorAll('[data-copy]').forEach((btn) => {
    btn.addEventListener('click', () => {
      const el = document.getElementById(btn.getAttribute('data-copy'));
      if (!el) return;
      const text = el.innerText.replace(/^\$\s?/gm, '');
      if (navigator.clipboard && navigator.clipboard.writeText) {
        navigator.clipboard.writeText(text).then(() => flashCopied(btn)).catch(() => {});
      }
    });
  });

  function escapeHtml(s) {
    return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  }

  /* ---------- Hero Specimen Switcher ---------- */
  const specimens = {
    clean: {
      rows: [
        ['V2.Note.code', '42', ''],
        ['V2.Note.heading', '"Café" (from title)', 'ok'],
        ['V2.Note.folder?.code', '7', 'ok'],
        ['Process runs', '2 separate cold opens', 'ok']
      ],
      console: [
        { cls: 'log-dim', text: '$ (cd direct && "$probe" check)' },
        { cls: 'log-ok', text: 'PASS: note 42 retains heading and folder 7' },
        { cls: 'log-dim', text: '$ (cd direct && "$probe" check)' },
        { cls: 'log-ok', text: 'PASS: note 42 retains heading and folder 7' }
      ]
    },
    damaged: {
      rows: [
        ['V2.Note.code', '42', ''],
        ['V2.Note.heading', '"Café" (from title)', ''],
        ['V2.Note.folder?.code', 'nil  ← severed post-migration', 'bad'],
        ['Control expectation', 'Must exit non-zero', 'ok']
      ],
      console: [
        { cls: 'log-dim', text: '$ (cd damaged && "$probe" damage)' },
        { cls: 'log-dim', text: '$ (cd damaged && "$probe" check)' },
        { cls: 'log-err', text: 'FAIL: note 42 lost its folder' },
        { cls: 'log-ok', text: 'Control detected the intended defect.' }
      ]
    }
  };

  const specRecord = document.getElementById('specimen-record');
  const specConsole = document.getElementById('specimen-console');
  const specPanel = document.getElementById('specimen-panel');

  function renderSpecimen(key) {
    const d = specimens[key];
    if (!d || !specRecord) return;
    specRecord.innerHTML = d.rows.map(([k, v, cls]) =>
      '<div class="store-record-row">' +
        '<span class="store-record-key">' + escapeHtml(k) + '</span>' +
        '<span class="store-record-val ' + cls + '">' + escapeHtml(v) + '</span>' +
      '</div>'
    ).join('');
    specConsole.innerHTML = '';
    d.console.forEach((line) => {
      const span = document.createElement('span');
      span.className = line.cls;
      span.textContent = line.text + '\n';
      specConsole.appendChild(span);
    });
    document.querySelectorAll('.specimen-tab').forEach((btn) => {
      const active = btn.getAttribute('data-spec') === key;
      btn.setAttribute('aria-selected', String(active));
      if (active && specPanel) specPanel.setAttribute('aria-labelledby', btn.id);
    });
  }

  document.querySelectorAll('.specimen-tab').forEach((btn) => {
    btn.addEventListener('click', () => renderSpecimen(btn.getAttribute('data-spec')));
  });
  renderSpecimen('clean');

  /* ---------- Schema V1 / V2 Highlighted Diff ---------- */
  function highlightSwiftLine(line) {
    const re = /(\/\/[^\n]*|"(?:\\.|[^"\\])*"|@[A-Za-z_]\w*(?:\([^)]*\))?|\b(?:import|enum|static|var|let|final|class|init|self)\b|\b(?:VersionedSchema|SchemaMigrationPlan|MigrationStage|Schema|PersistentModel|Folder|Note|Int|String|SwiftData)\b|\b\d+\b)/g;
    let out = '';
    let last = 0;
    let m;
    while ((m = re.exec(line)) !== null) {
      out += escapeHtml(line.slice(last, m.index));
      const tok = m[0];
      let cls = 'ty';
      if (tok.startsWith('//')) cls = 'cm';
      else if (tok.startsWith('"')) cls = 'st';
      else if (tok.startsWith('@')) cls = 'at';
      else if (/^\d+$/.test(tok)) cls = 'nm';
      else if (/^(import|enum|static|var|let|final|class|init|self)$/.test(tok)) cls = 'kw';
      out += '<span class="' + cls + '">' + escapeHtml(tok) + '</span>';
      last = re.lastIndex;
    }
    return out + escapeHtml(line.slice(last));
  }

  const v1Lines = [
    'import SwiftData',
    '',
    'enum V1: VersionedSchema {',
    '    static var versionIdentifier: Schema.Version { .init(1, 0, 0) }',
    '    static var models: [any PersistentModel.Type] { [Folder.self, Note.self] }',
    '',
    '    @Model final class Folder {',
    '        var code: Int',
    '        init(code: Int) { self.code = code }',
    '    }',
    '',
    '    @Model final class Note {',
    '        var code: Int',
    '-       var title: String',
    '        var folder: Folder?',
    '',
    '        init(code: Int, title: String, folder: Folder?) {',
    '            self.code = code',
    '            self.title = title',
    '            self.folder = folder',
    '        }',
    '    }',
    '}'
  ];

  const v2Lines = [
    'enum V2: VersionedSchema {',
    '    static var versionIdentifier: Schema.Version { .init(2, 0, 0) }',
    '    static var models: [any PersistentModel.Type] { [Folder.self, Note.self] }',
    '',
    '    @Model final class Folder {',
    '        var code: Int',
    '        init(code: Int) { self.code = code }',
    '    }',
    '',
    '    @Model final class Note {',
    '        var code: Int',
    '+       @Attribute(originalName: "title") var heading: String',
    '        var folder: Folder?',
    '',
    '        init(code: Int, heading: String, folder: Folder?) {',
    '            self.code = code',
    '            self.heading = heading',
    '            self.folder = folder',
    '        }',
    '    }',
    '}',
    '',
    'enum Upgrade: SchemaMigrationPlan {',
    '    static var schemas: [any VersionedSchema.Type] { [V1.self, V2.self] }',
    '    static var stages: [MigrationStage] {',
    '        [.lightweight(fromVersion: V1.self, toVersion: V2.self)]',
    '    }',
    '}'
  ];

  function renderCodeDiff(elId, lines) {
    const el = document.getElementById(elId);
    if (!el) return;
    el.innerHTML = lines.map((raw) => {
      if (raw.startsWith('+')) {
        return '<span class="diff-add">' + highlightSwiftLine(' ' + raw.slice(1)) + '</span>';
      }
      if (raw.startsWith('-')) {
        return '<span class="diff-del">' + highlightSwiftLine(' ' + raw.slice(1)) + '</span>';
      }
      return highlightSwiftLine(raw);
    }).join('\n');
  }

  renderCodeDiff('code-v1', v1Lines);
  renderCodeDiff('code-v2', v2Lines);

  /* ---------- Interactive Tamper Simulator ---------- */
  const tamperCases = [
    {
      label: 'Clean sealed copy',
      layer: 'Fixture.verify + UpgradeProbe check',
      badge: 'PASS',
      badgeClass: 'pass',
      diag: 'manifest sha256 == trustedDigest ✓\ninventory: 0 differences\nPASS: note 42 retains heading and folder 7',
      explain: 'The external trusted digest matches the canonical manifest, every file hash matches, and both cold reopens preserve heading "Café" and folder 7.'
    },
    {
      label: 'Delete Notes.store-wal sidecar',
      layer: 'Fixture.verify (preflight)',
      badge: 'BLOCKED',
      badgeClass: 'fail',
      diag: 'FixtureError.inventoryMismatch([\n  .missing("Notes.store-wal")\n])',
      explain: 'Caught before SwiftData ever opens the directory. Missing WAL sidecars would silently drop committed records while the main store appears readable.'
    },
    {
      label: 'Flip 1 byte in store payload',
      layer: 'Fixture.verify (SHA-256)',
      badge: 'BLOCKED',
      badgeClass: 'fail',
      diag: 'FixtureError.inventoryMismatch([\n  .changed("Notes.store")\n])',
      explain: 'Every regular file is streamed through CryptoKit SHA-256 during inventory comparison; byte-length and digest changes are reported in byte-sorted path order.'
    },
    {
      label: 'Drop note.folder post-migration',
      layer: 'UpgradeProbe check (control)',
      badge: 'CAUGHT',
      badgeClass: 'fail',
      diag: 'FAIL: note 42 lost its folder\n(exit status 1)',
      explain: 'Even though the SQLite file opened and migrated V1 → V2 cleanly, the validator asserts the logical relationship edge and rejects the severed link.'
    },
    {
      label: 'Replace store with symlink',
      layer: 'Inventory.walk (lstat + O_NOFOLLOW)',
      badge: 'REFUSED',
      badgeClass: 'warn',
      diag: 'FixtureError.linkedEntry("Notes.store")',
      explain: 'FixtureKit never follows symlinks and rejects hard links with st_nlink != 1 so external files cannot substitute or mutate fixture content.'
    },
    {
      label: 'Writer still holds SQLite WAL lock',
      layer: 'Fixture.seal (F_GETLK)',
      badge: 'REFUSED',
      badgeClass: 'warn',
      diag: 'FixtureError.writerStillOpen("Notes.store")',
      explain: 'Checks non-destructive POSIX record locks before hashing and runs a second full inventory pass to reject active writers.'
    },
    {
      label: 'Trial workspace nested inside fixture',
      layer: 'TrialRunner.destination (realpath + stat)',
      badge: 'REFUSED',
      badgeClass: 'warn',
      diag: 'TrialError.destinationInsideFixture',
      explain: 'Compares (st_dev, st_ino) identity after realpath so symlinks, aliases, and letter case cannot hide a workspace root inside the sealed original.'
    }
  ];

  const tamperList = document.getElementById('tamper-list');
  const tamperLayer = document.getElementById('tamper-layer');
  const tamperBadge = document.getElementById('tamper-badge');
  const tamperDiag = document.getElementById('tamper-diag');
  const tamperExplain = document.getElementById('tamper-explain');

  function selectTamper(idx) {
    const t = tamperCases[idx];
    if (!t) return;
    tamperLayer.textContent = t.layer;
    tamperBadge.textContent = t.badge;
    tamperBadge.className = 'pill ' + t.badgeClass;
    tamperDiag.textContent = t.diag;
    tamperExplain.textContent = t.explain;
    tamperList.querySelectorAll('.tamper-btn').forEach((b, i) => {
      b.setAttribute('aria-selected', String(i === idx));
    });
  }

  if (tamperList) {
    tamperCases.forEach((t, i) => {
      const btn = document.createElement('button');
      btn.type = 'button';
      btn.className = 'tamper-btn';
      btn.setAttribute('role', 'tab');
      btn.setAttribute('aria-selected', String(i === 0));
      btn.innerHTML = '<span>' + escapeHtml(t.label) + '</span><span class="mono" style="font-size:0.7rem;opacity:0.7;">→</span>';
      btn.addEventListener('click', () => selectTamper(i));
      tamperList.appendChild(btn);
    });
    selectTamper(0);
  }

  /* ---------- FixtureError & TrialError Catalog ---------- */
  const errorCatalog = {
    writer: [
      ['case directoryNotEmpty', 'Target directory must start completely empty before launching the writer.'],
      ['case invalidTimeout', 'Timeout was negative, infinite, or not a number; nothing was launched.'],
      ['case writerFailed(status: Int32)', 'Writer exited with a non-zero status code.'],
      ['case writerCrashed(signal: Int32)', 'Writer was terminated by a signal.'],
      ['case writerTimedOut', 'Writer exceeded timeout; stopped via SIGTERM then SIGKILL.'],
      ['case writerStillOpen(String)', 'POSIX F_GETLK detected an active lock held on a captured file.'],
      ['case changedDuringCapture', 'The fixture changed while it was being read: an entry was replaced after listing, or two passes differed.']
    ],
    manifest: [
      ['case untrustedManifest', 'Manifest SHA-256 did not match the caller-supplied trustedDigest.'],
      ['case malformedManifest', 'Invalid JSON, unknown keys, duplicate keys, or non-canonical formatting.'],
      ['case unsupportedFormat(Int)', 'Manifest format integer is not supported by this version (format 1).'],
      ['case invalidField(String)', 'Invalid origin, identifier, semantic version, commit hex, or provenance field.'],
      ['case manifestInsideFixture', 'Refuses to publish a manifest inside the fixture directory tree.'],
      ['case manifestExists', 'Atomic link(2) refused to overwrite an existing manifest file.']
    ],
    directory: [
      ['case unsafePath(String)', 'Path traversal (..), leading slash, empty component, backslash, or control byte.'],
      ['case linkedEntry(String)', 'Symbolic link or hard link (st_nlink > 1) encountered in fixture tree.'],
      ['case specialEntry(String)', 'Non-regular file such as a named pipe, socket, or device node.'],
      ['case collidingPaths(String)', 'Two paths collide under Unicode normalization and case folding.'],
      ['case unreadable(String)', 'File or directory could not be stat’d or opened safely.'],
      ['case limitExceeded(String)', 'Tree exceeded configured depth (16), entries (1,024), or totalBytes (1 GiB).'],
      ['case inventoryMismatch([InventoryDifference])', 'Actual files differed from the sealed manifest inventory.']
    ],
    diff: [
      ['case missing(String)', 'A file recorded in the sealed manifest is absent from disk.'],
      ['case unexpected(String)', 'An unrecorded file appeared inside the fixture directory.'],
      ['case changed(String)', 'File byte count or SHA-256 digest no longer matches the manifest.']
    ],
    trial: [
      ['case destinationUnavailable', 'workspaceRoot could not be resolved or the unique trial folder could not be created.'],
      ['case destinationInsideFixture', 'workspaceRoot resolves to the fixture directory or anywhere inside it.'],
      ['case copyFailed', 'Copying the sealed fixture into the disposable workspace threw an error.'],
      ['case copyRejected(FixtureError)', 'The freshly copied workspace failed Fixture.verify before migration started.'],
      ['case invalidTimeout', 'Timeout was negative, infinite, or not a number; nothing was launched.'],
      ['case childNotLaunched', 'TrialWorkspace.run could not launch the child executable.'],
      ['case childFailed(status: Int32)', 'The child migration process exited with a non-zero status code.'],
      ['case childCrashed(signal: Int32)', 'The child migration process terminated by signal.'],
      ['case childTimedOut', 'Child exceeded timeout and was killed via SIGKILL.'],
      ['case fixtureChanged(FixtureError, migrationError:)', 'Original fixture no longer matched its seal after the trial; quarantine it.'],
      ['case workspaceNotRemoved(migrationError:)', 'Cleanup was attempted but failed, so the temporary workspace may still be on disk.']
    ],
    rename: [
      ['case nameInUse(RecordID, PropertyName)', 'The rename would overwrite another property and hide its loss.']
    ],
    report: [
      ['case invalidField(String)', 'A name, commit, digest or environment value is not allowed in a report. Names the field only.'],
      ['case unknownCase(String)', 'A result was recorded for a case that was not planned.'],
      ['case unplannedCheck(String)', 'A result holds a check that its case did not plan.'],
      ['case unsupportedFormat(Int)', 'The report has a format number this version does not know.'],
      ['case malformedReport', 'The bytes are not canonical, or the outcomes do not follow from the content.'],
      ['case reportExists', 'A file is already at the destination. It is never replaced.']
    ]
  };

  const errorListEl = document.getElementById('error-list');
  function renderErrors(cat) {
    const items = errorCatalog[cat];
    if (!items || !errorListEl) return;
    errorListEl.innerHTML = items.map(([sig, desc]) =>
      '<div class="error-item"><code>' + escapeHtml(sig) + '</code><span>' + escapeHtml(desc) + '</span></div>'
    ).join('');
    document.querySelectorAll('.error-tab').forEach((tab) => {
      tab.setAttribute('aria-selected', String(tab.getAttribute('data-errcat') === cat));
    });
  }

  document.querySelectorAll('.error-tab').forEach((tab) => {
    tab.addEventListener('click', () => renderErrors(tab.getAttribute('data-errcat')));
  });
  renderErrors('writer');

  /* ---------- Scroll reveal ---------- */
  const revealEls = document.querySelectorAll('[data-reveal]');
  if ('IntersectionObserver' in window) {
    const io = new IntersectionObserver((entries) => {
      entries.forEach((entry) => {
        if (entry.isIntersecting) {
          entry.target.classList.add('is-visible');
          io.unobserve(entry.target);
        }
      });
    }, { threshold: 0.08 });
    revealEls.forEach((el) => io.observe(el));
  } else {
    revealEls.forEach((el) => el.classList.add('is-visible'));
  }
})();
