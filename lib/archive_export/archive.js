// 結果のアーカイブ（export:archive）用。サーバーを止めた後も動くよう、Stimulus を使わず素の JS で書く。
// JS が動かなくても結果は読める。できなくなるのは部門へのスクロールと写真の拡大だけ
document.addEventListener("DOMContentLoaded", () => {
  // 配布済みの /events/<slug>/results?category=food は /archives/<slug>/results?category=food に転送されてくる。
  // 静的配信ではクエリで中身を変えられないため、全部門を並べたページの該当する部門までスクロールする
  const category = new URLSearchParams(window.location.search).get("category")
  if (category && !window.location.hash) {
    document.getElementById(category)?.scrollIntoView()
  }

  // shared/_zoomable_image のボタンを押したら写真を拡大する（lightbox_controller.js と同じ動き）
  const dialog = document.querySelector("[data-lightbox-target='dialog']")
  const image = document.querySelector("[data-lightbox-target='image']")
  if (!dialog || !image) return

  document.querySelectorAll("[data-lightbox-src]").forEach((button) => {
    button.addEventListener("click", () => {
      image.src = button.dataset.lightboxSrc
      image.alt = button.dataset.lightboxAlt
      dialog.showModal()
    })
  })

  // 会場ではスマホで片手で見るため、×ボタンだけでなく画面のどこを押しても閉じる
  dialog.addEventListener("click", () => dialog.close())
  // 次に開いたとき前の写真が一瞬見えないよう、閉じたら消す
  dialog.addEventListener("close", () => {
    image.removeAttribute("src")
    image.alt = ""
  })
})
