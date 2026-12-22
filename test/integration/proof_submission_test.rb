require "test_helper"

# Minha área é só o painel; o envio é em "Enviar comprovação", escolhendo o mês de referência.
class ProofSubmissionTest < ActionDispatch::IntegrationTest
  setup do
    @inf = Influencer.create!(name: "Ana", feed_goal: 1, stories_goal: 4, tiktok_goal: 1, cash_value: 1000)
    @user = @inf.create_user!(email_address: "ana@x.test", password: "password", role: "influencer", activated_at: Time.current)
    post session_path, params: { login: @user.email_address, password: "password" }
  end

  test "minha área não tem envio" do
    get portal_path
    assert_response :success
    assert_select "form input[type=file]", 0
    assert_select "#comprovar", 0
  end

  test "minha área tem atalhos para enviar, ver comprovações e o cupom" do
    @inf.update!(coupon_code: "CGANA")
    get portal_path
    assert_response :success
    assert_select ".quick-actions a[href='#{new_proof_path}']", text: /Enviar comprovações/
    assert_select ".quick-actions a[href='#{proofs_path}']", text: /Minhas comprovações/
    assert_select ".quick-coupon", text: /CGANA/
    # Sem Shopify no teste: avisa que o cupom não está liberado, sem botão de copiar
    assert_select ".quick-coupon .qa-error"
    assert_select ".quick-coupon button", 0
  end

  test "cupom da Shopify mostra usos disponíveis e quantos já foram usados" do
    @inf.update!(coupon_code: "CGANA")
    info = { ok: true, code: "CGANA", usage_limit: 3, used: 1, remaining: 2, status: "ACTIVE" }
    Influencer.class_eval { alias_method :__orig_coupon_info, :coupon_info; define_method(:coupon_info) { info } }
    get portal_path
    assert_select ".quick-coupon .qa-facts", text: /2\s*de 3 usos livres/
    assert_select ".quick-coupon .qa-facts", text: /Usado\s*1x/
    assert_select ".quick-coupon button", text: /Copiar/
  ensure
    Influencer.class_eval { alias_method :coupon_info, :__orig_coupon_info; remove_method :__orig_coupon_info }
  end

  test "envia comprovação de feed só com link, fora do prazo só para o mês atual" do
    travel_to Date.new(2026, 12, 20)
    current = Date.current.beginning_of_month
    get new_proof_path
    assert_response :success
    assert_select "input[type=hidden][name='proof[month]'][value='#{current}']"

    post proofs_path, params: { proof: { kind: "feed", month: current.prev_month.to_s, link: "instagram.com/p/abc" } }
    assert_response :unprocessable_entity

    post proofs_path, params: { proof: { kind: "feed", month: current.to_s, link: "instagram.com/p/abc" } }
    assert_equal current, @inf.proofs.last.month
    assert_redirected_to portal_path(mes: current.strftime("%Y-%m"))
  end

  test "no prazo do mês anterior: escolhe entre o mês passado e o atual" do
    travel_to Date.new(2026, 12, 4)
    get new_proof_path
    assert_select "input[type=radio][name='proof[month]']", 2
    assert_select "label[for='proof_month_2026-11-01']", text: /até 10\/12\/2026/

    post proofs_path, params: { proof: { kind: "feed", month: "2026-11-01", link: "instagram.com/p/abc" } }
    assert_equal Date.new(2026, 11, 1), @inf.proofs.last.month
    assert_redirected_to portal_path(mes: "2026-11")
  end

  test "mês já cumprido: tela avisa que o próximo envio é no mês seguinte" do
    travel_to Date.new(2026, 12, 20)
    @inf.statement_for(Date.current).update_columns(review_status: "approved")
    get new_proof_path
    assert_select ".callout", text: /já foram cumpridas/
    assert_select "input[name='proof[month]']", 0
  end

  test "editar não troca o mês da comprovação" do
    travel_to Date.new(2026, 12, 20)
    proof = @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/abc")
    patch proof_path(proof), params: { proof: { month: "2026-09-01", link: "https://instagram.com/p/novo" } }
    assert_redirected_to proof_path(proof)
    assert_equal Date.new(2026, 12, 1), proof.reload.month
    assert_equal "https://instagram.com/p/novo", proof.link
  end

  test "stories sem print não vai" do
    travel_to Date.new(2026, 12, 20)
    post proofs_path, params: { proof: { kind: "stories", month: Date.current.beginning_of_month.to_s } }
    assert_response :unprocessable_entity
    assert_equal 0, @inf.proofs.count
  end

  test "influenciadora não acessa os prazos" do
    get edit_settings_path
    assert_redirected_to root_path
  end

  test "envio direto: o arquivo já está no storage e o formulário manda só o signed id do vídeo" do
    get new_proof_path
    assert_select "input[type=file][data-direct-upload-url]"
    assert_select "form[data-controller~=form-check]"
    blob = ActiveStorage::Blob.create_and_upload!(io: StringIO.new("video"), filename: "story.mov", content_type: "video/quicktime")
    assert_difference -> { @inf.proofs.count } do
      post proofs_path, params: { proof: { kind: "stories", month: Date.current.beginning_of_month.to_s, images: ["", blob.signed_id] } }
    end
    assert_equal "story.mov", @inf.proofs.last.images.first.filename.to_s
  end
end
