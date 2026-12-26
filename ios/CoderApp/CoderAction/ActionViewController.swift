import UIKit

/// "Add to a Coder chat" in the share sheet: a list of recent chats. A tap
/// saves what was shared for that chat and opens the app on it.
final class ActionViewController: ShareViewController {
    private lazy var chats = RecentChats(appID: appID)?.load() ?? []
    private var list: UINavigationController?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        let table = UITableViewController(style: .insetGrouped)
        table.title = String(localized: "Add to a chat")
        table.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.finish() }
        )
        table.tableView.dataSource = self
        table.tableView.delegate = self
        let list = UINavigationController(rootViewController: table)
        addChild(list)
        list.view.frame = view.bounds
        list.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(list.view)
        list.didMove(toParent: self)
        self.list = list
    }

    /// The user picks a chat first.
    override func start() {}

    private func pick(_ chat: ShareInbox.Target?) {
        // The spinner is behind the list.
        list?.willMove(toParent: nil)
        list?.view.removeFromSuperview()
        list?.removeFromParent()
        list = nil
        Task { await share(to: chat) }
    }
}

extension ActionViewController: UITableViewDataSource, UITableViewDelegate {
    func numberOfSections(in tableView: UITableView) -> Int { 2 }

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int {
        section == 0 ? 1 : chats.count
    }

    func tableView(_ tableView: UITableView, titleForHeaderInSection section: Int) -> String? {
        section == 1 && !chats.isEmpty ? String(localized: "Recent chats") : nil
    }

    func tableView(_ tableView: UITableView, titleForFooterInSection section: Int) -> String? {
        guard section == 1, chats.isEmpty else { return nil }
        return String(localized: "Your recent chats show here after you use Coder. With the app lock on, they stay hidden.")
    }

    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "chat") ?? UITableViewCell(style: .default, reuseIdentifier: "chat")
        var content = cell.defaultContentConfiguration()
        if indexPath.section == 0 {
            content.text = String(localized: "New chat")
            content.image = UIImage(systemName: "square.and.pencil")
        } else {
            content.text = chats[indexPath.row].title
            content.textProperties.numberOfLines = 2
        }
        cell.contentConfiguration = content
        cell.accessibilityTraits = .button
        return cell
    }

    func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
        pick(indexPath.section == 0 ? nil : chats[indexPath.row].target)
    }
}
