# PDF Reader

A personal, fully offline document reader for **Android** and **Windows**, built with Flutter.
No internet, no login, no ads, no tracking.

- **PDF** (PDFium via [pdfrx](https://pub.dev/packages/pdfrx)): smooth scrolling, pinch / Ctrl+wheel zoom, thumbnails,
  go to page, search, text selection & copy, continuous or one-page mode, 1/2/3 pages side by side (PC),
  night mode, remembers last page, share, print, tabs (PC).
- **Editing**: highlight, underline, strike-out, pen, notes, reusable signatures, replace text (incl. Bangla),
  rotate / delete / reorder / extract pages, merge PDFs, Save or Save as copy.
- **Bijoy ↔ Unicode**: fix SutonnyMJ text on a PDF page, copy selection as Unicode, converter box.
- **Word / Excel / PowerPoint** (view only): DOCX, XLSX (multiple sheets), PPTX (slide by slide),
  zoom, search, copy, save as PDF, print.

Builds run on GitHub Actions only (see `.github/workflows/build.yml`); every push to `main` publishes a
release with the Android APK, a Windows portable ZIP and a Windows installer.

Bengali step-by-step guide: [GUIDE-bn.md](GUIDE-bn.md)
