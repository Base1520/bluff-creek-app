# Preview stand-ins

`deacon-preview-api.js` and `office-preview-api.js` replace the live adapters so the two pages can
be opened locally without a database. They hold fictional families. Load one of them *instead of*
the real adapter; never ship a page that points at these.
