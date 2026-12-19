# School certificate templates

`school_leaving_certificate.png` is the bundled original landscape template (3508 × 2480). Keep its layout unchanged: PDF overlays use relative coordinates. The app loads the asset automatically, prints the serial below the header and applies fifteen low-opacity diagonal student-name watermarks.

Leaving certificates are issued online by owner/principal using an atomic global Firestore sequence and immutable snapshots in `school_leaving_certificates` and `school_leaving_certificate_control/sequence`. Each student and leaving date is one issuance; reprints use the original snapshot. A different verified departure date creates a new certificate. The control document must never be reset separately from the certificate records. Deploy the verified Firestore rules before use. The normal school backup/restore catalog does not yet include these two collections; retain both together using a consistent privileged Firestore backup before any database reset or migration. No student records belong in this asset directory.

## Award certificates

The five original uploaded JPG backgrounds are bundled here as `cert_template_1.jpg` through `cert_template_5.jpg`, along with the supplied crest `logo_2.png`. Template 1 is pastel, 2 is portrait cyan, 3 is teal/gold, 4 is navy/gold, and 5 is emerald/gold. Original aspect ratios are preserved on A4, with whitespace where needed. Decorative titles and award names use the bundled Cinzel Decorative and Great Vibes fonts (OFL license files in assets/fonts). The owner or principal selects a certificate category, template and verified achievement details. These award PDFs are generated on demand, without a new Firestore issuance record or automatically inferred rankings. Official leaving certificate history and numbering are unaffected.

### Cyan Ribbon (template 2)
The portrait layout places the school crest in the upper cyan ribbon. Its existing central seal has a vector white circular border, fixed white **Best Award** lettering and three white stars above and below. A large script Certificate heading is followed by a type-dependent uppercase subtitle. The recipient and explicit award/position remain separate beneath the seal. Other templates, original backgrounds and official leaving certificates are unchanged.
