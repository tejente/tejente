// What the two public pages of a one-time secret share (ADR-103, ADR-104): how they post and how they tell a
// refusal. No LiveView: nothing here may send the address of the page.

export const paragraph = (text, kind) => {
  const element = document.createElement("p")
  element.className = `cj-notice ${kind}`
  element.setAttribute("role", "alert")
  element.textContent = text
  return element
}

export const poster = () => {
  const csrf = document.querySelector("meta[name='csrf-token']").getAttribute("content")

  return (path, body) =>
    fetch(path, {
      method: "POST",
      credentials: "same-origin",
      cache: "no-store",
      referrerPolicy: "no-referrer",
      headers: {"content-type": "application/json", "x-csrf-token": csrf},
      body: JSON.stringify(body)
    })
}

// What the server answered. A 403 that is not one of ours is a CSRF token that went stale: it says nothing
// about the link.
export const answerReader = root => async response => {
  const answer = await response.json().catch(error => {
    if (response.status === 403) return {}
    throw error
  })
  if (response.status === 403 && answer.error !== "invalid_pin") {
    return {message: root.dataset.stale}
  }
  return answer
}
