document.querySelector("button").onclick = async () => {
    const status = document.getElementById("status");
    try {
        const [tab] = await browser.tabs.query({currentWindow: true, active: true});
        await browser.scripting.executeScript({
            target: {tabId: tab.id},
            func: () => {
                const key = "quiet-reader-style";
                const existing = document.getElementById(key);
                if (existing) { existing.remove(); return; }
                const style = document.createElement("style");
                style.id = key;
                style.textContent = "article,main {max-width: 70ch !important; margin-inline: auto !important;} p,li {line-height: 1.75 !important; font-size: 19px !important;}";
                document.head.append(style);
            }
        });
        status.textContent = "Готово";
    } catch {
        status.textContent = "Открой обычную страницу HTTP или HTTPS.";
    }
};
