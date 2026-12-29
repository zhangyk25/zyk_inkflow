# Third-party notices

InkFlow is a derivative work built on the following open-source projects. Their
licences and copyright notices are retained in this repository.

| Component | Licence | Copyright / source | How it is used |
| --- | --- | --- | --- |
| **DrawBook** | MIT | Copyright (c) 2026 DrawBook contributors — https://github.com/mrSingh007/DrawBook | Base application: handwriting canvas (PencilKit), PDF annotation, tool bar, notebook library, persistence, exports. The root `LICENSE` is DrawBook's licence. |
| **Noty** | MIT | Copyright (c) 2026 Malik Abdullah Amir — https://github.com/amirm11248/Noty | Reference and adapted code for offline Office handling: ZIP central-directory reader (`OfficeZIPReader`), DOCX text fallback, and the WebKit-based docx pagination session (`DocxRenderSession.swift`, adapted as `DOCXPreviewPDFSession`). Error strings and identifiers renamed. |
| **docx-preview** | Apache-2.0 | Copyright Volodymyr Baydalka — https://github.com/VolodymyrBaydalka/docxjs | Bundled as `DrawBook/Resources/docx-preview.min.js`; renders DOCX to HTML in an off-screen WKWebView. Licence text: `DrawBook/Resources/DOCXPreview-LICENSE.txt`. |
| **JSZip** | MIT (MIT-or-GPLv3 dual licence, MIT option chosen) | Copyright Stuart Knightley, David Duponchel — https://github.com/Stuk/jszip | Bundled as `DrawBook/Resources/jszip.min.js`; reads DOCX packages inside the WebKit renderer. Licence text: `DrawBook/Resources/JSZip-LICENSE.txt`. |
| **Pako** | MIT | Copyright Andrei Tuputcyn — https://github.com/nodeca/pako | Bundled inside JSZip (deflate/inflate in JS). Licence text: `DrawBook/Resources/Pako-LICENSE.txt`. |

System frameworks (SwiftUI, UIKit, PencilKit, PDFKit, WebKit, CoreText, zlib) are
provided by Apple / the platform SDK and are not redistributed here.

InkFlow's own additions (import centre, Office conversion glue, habit engine and
views) are released under the same MIT licence as the base project.
