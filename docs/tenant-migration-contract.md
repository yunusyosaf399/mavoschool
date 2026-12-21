# Tenant migration contract

Preserve the original Suffah screens, data models, field validation, workflows and print outputs. Do not substitute reduced forms. Platform administration remains separate.

## Inspected source inventory
- students_page.dart: admission wizard, student profile, promotion, status, exit, alumni, library and discipline.
- admission_repository.dart: students, counters, class_rosters, student_photo_directory, inventory_student_directory; parent portal repository and atomic directory HTTP operations.
- school_repository.dart: classes, students, class_rosters, system_migrations, status_history; shared sync and atomic directory HTTP operations.
- staff_repository.dart: staff, teacher_assignments, teacher_class_links, counters, classes/subjects, system_migrations; shared sync and atomic directory HTTP operations.
- staff_page.dart: staff registration, subject catalog and attendance teacher assignments.
- classes_page.dart: class name and optional section, subject catalog.
- owner_dashboard.dart: original navigation, reports, analytics, cache and communication integration.

## Acceptance gates
1. Keep original screens and serialization unchanged except dependency wiring and configurable school branding.
2. Scope every collection, transaction, batch, query and server endpoint to an authorized school. No global fallback in production.
3. Preserve atomic counters, roster projections and teacher assignments. Do not bypass server atomic operations.
4. Namespace caches, background jobs and R2 objects by school and account; verify authorization on server.
5. Test original workflows, cross-tenant denial, suspension, account switching and offline behavior before enabling each module.
6. Simplified tenant classes/students/staff are disconnected and their client rules quarantined. Existing documents are not deleted; inspect and explicitly migrate any test records before enabling original schemas.
7. Do not mount the original AuthGate or OwnerDashboard until their transitive data dependencies are scoped.
