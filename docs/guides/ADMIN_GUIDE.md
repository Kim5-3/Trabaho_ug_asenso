# Trabaho ug Asenso — Guide for system administrators

Administrators manage accounts and roles, read the audit log and adjust system settings. They also hold every PESO permission. For installation, backups and updates, see the [deployment guide](../DEPLOYMENT.md).

> Keep at least **two** active administrator accounts, held by different people. The system refuses to suspend, demote or erase the last active administrator, and nobody can change their own account from the admin pages.

---

## 1. First administrator

The first administrator is created on the server (`npm run create-admin`, see the deployment guide). There is no default password. Every later account is created in the web app.

## 2. Staff accounts — **Users**

Residents, employers and training providers register themselves. **PESO officers, barangay personnel and administrators** are created here:

1. **Users → New staff account.** Enter the full name, the official e-mail and the role. For barangay personnel, tick their barangays.
2. The system shows a **one-time link** (valid 72 hours) for the person to choose their own password. If e-mail is set up, the link is also e-mailed. If not, the screen says so: give the link to the person yourself through an official channel. You never know or set anyone's password.
3. The link works once. If it expires, open the account and use **Password link** to issue a new one.

On an account's page:

| Action | Effect |
|---|---|
| **Suspend** / **Reactivate** | Suspension signs the person out immediately and blocks sign-in. Record a reason; it goes to the audit log. |
| **Deactivate** | For people who have left. Their records and the history of their actions stay. |
| **Change role** | Between PESO officer, barangay personnel and administrator only. The person is signed out; barangay assignments are removed if the new role is not barangay personnel. Residents, employers and providers keep their role. If someone needs staff access, create a separate staff account. |
| **Assigned barangays** | Which barangays a barangay staff member can see. Without any, they see no residents. |
| **Password link** | Issues a one-time password link (replaces older unused ones). Not offered for staff-managed residents, who have no e-mail address: staff use **Give online access** on the resident's record instead. |
| **Erase account** | Permanent; see section 4. |

Viewing an account's details is itself recorded in the audit log.

## 3. Audit log

**Audit log** shows who did what and when: sign-ins and failed sign-ins, approvals, resident records viewed, reports generated, referrals, account changes, settings changes and erasures. Filter by period, action, the person (name or e-mail) or a record id. Open an entry for its details, IP address and browser. Entries cannot be edited or deleted in the app.

Staff-assisted registrations appear as *resident.assisted_register* (with how consent was given and the notice version), later edits by staff as *resident.assisted_update*, and the hand-over to the resident as *resident.online_access*. Staff opening a resident's certificate copy or livelihood document appears as *file.download*; PESO's certificate checks as *certificate.verified* / *certificate.rejected*.

Use it to answer questions such as "who viewed this resident's record?" (filter by the resident's account id) or "what changed on this account?" (the **Open in audit log** link on the account's page).

## 4. Erasure requests (Data Privacy Act)

Residents, employers and providers can delete their own account from **Account → Delete my account**. When someone asks the office instead (for example by letter):

1. Confirm the person's identity according to the city's procedure.
2. Open the account under **Users**, choose **Erase account**, enter the reason (for example "written request received 3 March"), and type `ERASE`.

What happens:

- **Removed:** name, contact details, password, profile, skills, education, work history, certifications, uploaded files (also from the server disk), notifications, and notes in applications, referrals and outcomes. Open applications and referrals are withdrawn.
- **Kept without identity:** the barangay and employment situation, and the facts of past hires, completions, assistance, referrals and confirmed outcomes, so the city's statistics stay correct. Reports then show "Erased account".
- If the person owned a business or training institution that has other staff accounts, ownership passes to the longest-serving staff member (who is notified) and the listings stay open. Without other staff, the open listings are closed. The organisation record stays in both cases.
- Staff accounts of employers and training providers are created by the organisation's owner (**Invite staff**), not on the Users page. When the owner removes such a person, the account is deactivated. It then appears as *Deactivated* under **Users**.
- The audit log keeps who erased the account, when and why (no name or e-mail).
- Staff accounts cannot delete themselves. Deactivate them instead, so the record of official actions stays accountable.
- Copies in **backups** remain until those backups expire under the retention policy.

## 5. System settings

| Setting | Meaning |
|---|---|
| **Small-count threshold** (3–20, default 5) | Counts below this are shown as "<5" (or the set number) in barangay-level and breakdown figures, so individuals cannot be singled out. |
| **Referral reminder (days)** (1–90, default 14) | Days an open referral waits before the resident and the referrer get one reminder. |
| **Privacy notice version** | Stored with each resident's consent. Change it only when the Data Protection Officer approves a new notice. |

**Matching settings** (separate menu) sets the weights of the job-matching score (skills, education, experience, location, preferences; they must add up to 100%) and the minimum score for a recommendation. The **Experimental KNN comparison** compares the main method with an experimental machine-learning method on current data. It is for evaluation only and does not change anyone's recommendations.

Every settings change is recorded in the audit log with the old and new value.

## 6. Reference data

Barangay centre points (used on the barangay overview map) must come from an **official source**. Enter them under **Barangay overview → Centre point**. Until a barangay has one, the overview says so instead of guessing a location.

## 7. Routine

- Weekly: look through the audit log for failed sign-ins, unexpected exports or account changes.
- When staff leave or change jobs: deactivate or change the role the same day.
- Every few months: check the list of administrators and PESO officers; remove access that is no longer needed.
