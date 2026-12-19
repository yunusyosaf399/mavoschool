# Responsive syllabus and timetable workspace

Syllabus: academic-year/class selectors first, Timetable and Term dates & exams
as primary actions, all less-used tools in More. Search and status filters,
subject cards with publication status and per-subject teaching progress,
and responsive columns. The curriculum editor groups import and AI actions.

Timetable: Generate, Add period, Full screen and Print in a compact action
area. Archive/delete in the management menu, archived schedules collapsed.
Class and teacher selectors share a row where space allows. Grid is default;
List remains available. Tap a grid cell for details or authorized period edits.
The class column stays visible during horizontal scrolling. Weekly schedules
choose a weekday; daily schedules choose the repeating template or Friday.
Full-screen preview supports device rotation and a mobile rotate action.
Platform orientation restrictions may override the request.

PDF: same class/time matrix, A4 landscape, school branding and contact info,
day/Friday sections, six time columns per band, repeated class labels.
Empty cells mean no published period, not an invented teaching assignment.
Different time ranges get distinct columns. Android and Windows native print
requests use the document orientation. Other print jobs retain portrait
when their PDF is portrait. Existing permissions and data are unchanged.
Full-screen preview is a scoped snapshot; exit/refresh to obtain changes.
No extra Firestore or Functions deployment is needed for this UI update;
the earlier timetable lifecycle rules still need to be deployed and validated.
