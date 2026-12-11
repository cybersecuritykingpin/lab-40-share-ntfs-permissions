# Lab 40 — Troubleshoot share and NTFS permissions

A user gets "Access is denied" on a file share, even though IT says they have Full Control. This is one of the most common file-server tickets, and the fix depends on knowing that Windows checks two separate permission lists.

You deploy a small Active Directory environment in your own Azure subscription: a domain controller, **DC01**, and a member server, **APP01**. A script breaks something in one of 3 ways. Each break comes with a ticket. You investigate with the same tools admins use at work, fix the cause, and run a verifier that reports `PASS` or `FAIL`.

## What you'll learn

When someone opens a folder over the network, Windows checks:

1. **Share permissions**, set on the share (Read, Change, or Full Control).
2. **NTFS permissions**, set on the folder and files (the **Security** tab).

The user gets the **more restrictive** of the two. Full Control on the share means nothing if NTFS says no, and NTFS Modify means read-only if the share only allows Read. NTFS permissions also flow down to subfolders through **inheritance**, unless a subfolder has inheritance turned off.

A common design is to let all authenticated users through at the share and control access with NTFS. That's how this lab's healthy state is built.

Microsoft's reference: [Access Denied when you access an SMB file share](https://learn.microsoft.com/troubleshoot/windows-client/networking/access-denied-access-smb-file-share).

## The environment

APP01 hosts the share `\\APP01\Finance` from `C:\Shares\Finance`:

```text
C:\Shares\Finance
├── Q3-budget.txt
└── Payroll
    └── payroll-run.txt
```

| Account | Group | Should have |
|---|---|---|
| maria.g | Finance | Read and save everywhere in the share, including Payroll |
| tom.b | (none) | No access |

## 1. Deploy the lab

You need:

- An Azure subscription where you can create a resource group, two Windows VMs, networking, and VM Run Commands
- [Terraform](https://developer.hashicorp.com/terraform/install) 1.7 or later and the [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli)
- A Remote Desktop client
- Your current public IPv4 address (search "what is my IP")

Run these commands locally from the repository root:

```sh
az login
terraform init
terraform apply
```

Enter your Azure subscription ID and your public IPv4 address with `/32` on the end, for example `203.0.113.42/32`. Review the plan and approve it.

Terraform creates both VMs, promotes DC01 to a new forest, joins APP01 to the domain, and creates the share, folders, and test accounts. Each VM restarts once on its own. **The whole apply takes about 30–45 minutes.** Azure charges apply while the lab exists.

When it finishes, get your connection details:

```sh
terraform output -raw dc_rdp_address
terraform output -raw app01_rdp_address
terraform output -raw domain_admin_password
```

Run the password command in a private terminal. Terraform state holds the generated passwords, so keep state, plans, and passwords private until teardown is complete.

## 2. Connect

Use Remote Desktop to connect to both servers as `CORP\Administrator` with the domain admin password:

- **DC01** is where you run the lab script and make most changes.
- **APP01** is the server where users hit the problem.

Each `Break` prints the test accounts and their passwords. Both can log on to APP01 over Remote Desktop. Reproduce each ticket as **maria.g**: open `\\APP01\Finance` in File Explorer, open a file, and try saving a new one.

## 3. Work a ticket

On DC01, open **Windows PowerShell as Administrator** and start a scenario:

```powershell
C:\Lab\Invoke-Lab.ps1 -Action Break -Scenario 1
```

The script breaks the environment and prints the ticket. Then:

1. Reproduce the symptom.
2. Collect evidence (see the tools below).
3. Find the cause and fix it.
4. Check your fix:

   ```powershell
   C:\Lab\Invoke-Lab.ps1 -Action Verify
   ```

Verify sets fresh passwords for the test accounts, connects to the share as maria.g and tom.b, and tries to read and save files in Finance and Payroll. A fix that works only by breaking something else fails.

Work through scenarios 1 to 3. Each `Break` starts from a clean, healthy state.

| Scenario | Ticket |
|---|---|
| 1 | Access Denied on the Finance share, despite Full Control on the share |
| 2 | Finance works, but the Payroll folder doesn't |
| 3 | Files open, but nothing can be saved |

Stuck? The answers and explanations are in [SOLUTIONS.md](SOLUTIONS.md). Try each ticket on your own first.

### Tools to use

On **APP01**, as CORP\Administrator:

| Command | What it tells you |
|---|---|
| `Get-SmbShareAccess -Name Finance` | Share permissions |
| `icacls C:\Shares\Finance` and `icacls C:\Shares\Finance\Payroll` | NTFS permissions. `(I)` means inherited |
| Folder **Properties › Security › Advanced › Effective Access** | What a user can actually do on the folder |
| `Get-SmbSession` and `Get-SmbOpenFile` | Who is connected right now |

As **maria.g**, `whoami /groups` shows which groups her logon token includes.

### Start over

If you get lost or break something else, restore the healthy state:

```powershell
C:\Lab\Invoke-Lab.ps1 -Action Reset
```

## 4. Tear down

From your local repository, record the resource group name, then destroy everything. Enter the same values you used to deploy.

```sh
terraform output -raw resource_group_name
terraform destroy
az group exists --name YOUR_LAB_RESOURCE_GROUP --subscription YOUR_SUBSCRIPTION_ID
```

The last command should print `false`. After teardown, delete local state backups, saved plans, and any copies of the passwords.

## Troubleshooting the lab itself

- **Apply fails at a Run Command step** (`initialize-forest`, `join-domain`, or `initialize-lab`). Read that step's output in the Azure portal: open the VM, then **Operations → Run command**. From the command line: `az vm run-command show --resource-group YOUR_LAB_RESOURCE_GROUP --vm-name lab40-dc --name initialize-lab --expand instanceView`. Steps on APP01 use `--vm-name lab40-app01`. Run `terraform apply` again to retry; finished steps are skipped.
- **RDP times out.** Make sure both VMs are running and that your public IP still matches the `/32` you entered. If it changed, run `terraform apply` with the new address.
- **You can't log on to APP01 with a domain account.** Log on as `.\labbootstrap` with `terraform output -raw bootstrap_password`, then check that APP01 can reach DC01.
- **Verify says it can't reach APP01.** Wait for APP01 to finish any restart and try again.
- **Terraform reports a VM size restriction.** Pick a size or region your subscription allows: `-var 'vm_size=YOUR_SIZE'`, `-var 'member_vm_size=YOUR_SIZE'`, or `-var 'location=YOUR_REGION'`. Use the same values at teardown.

## Safety notes

- Inbound RDP is allowed only from the single IP address you enter. Everything else from the internet is denied. No scenario changes the network rules or Remote Desktop.
- Each VM reaches the internet outbound through its own public IP (for Windows Update and activation). Nothing from the internet can start a connection to the VMs except RDP from your IP.
- All names, accounts, passwords, and the `corp.example.test` domain are fictional. Test account passwords the lab prints are for this lab only.

To check the Terraform configuration locally, run `terraform fmt -check -recursive`, `terraform validate`, and `terraform test` after `terraform init`.

## License

[MIT](LICENSE)
