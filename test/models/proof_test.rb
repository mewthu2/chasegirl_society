require "test_helper"

class ProofTest < ActiveSupport::TestCase
  setup do
    @inf = Influencer.create!(name: "Bia", feed_goal: 1, stories_goal: 4, tiktok_goal: 0, cash_value: 1000)
  end

  def photo = fixture_file_upload("story.png", "image/png")

  test "feed: só link" do
    assert @inf.proofs.new(kind: "feed", link: "https://instagram.com/p/x").valid?
    proof = @inf.proofs.new(kind: "feed", images: [photo])
    assert_not proof.valid?
    assert proof.errors[:link].any?
  end

  test "stories: só print, sem link" do
    proof = @inf.proofs.new(kind: "stories", link: "https://instagram.com/stories/x")
    assert_not proof.valid?
    assert proof.errors[:images].any?
    proof = @inf.proofs.create!(kind: "stories", link: "https://instagram.com/stories/x", images: [photo])
    assert_nil proof.link
  end

  test "tiktok: só link" do
    @inf.update!(tiktok_goal: 1)
    assert @inf.proofs.new(kind: "tiktok", link: "https://tiktok.com/x").valid?
    assert_not @inf.proofs.new(kind: "tiktok", images: [photo]).valid?
  end

  test "fora do prazo do mês anterior: envio só do mês atual; cumprido o mês, só no mês seguinte" do
    travel_to Date.new(2026, 12, 15)
    current = Date.current.beginning_of_month
    proof = @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x", month: current)
    assert_equal current, proof.month
    late = @inf.proofs.new(kind: "feed", link: "https://instagram.com/p/x", month: current.prev_month)
    assert_not late.valid?
    assert_match "terminou em 10/12/2026", late.errors[:base].join
    assert_not @inf.proofs.new(kind: "feed", link: "https://instagram.com/p/x", month: current.next_month).valid?
    assert_equal [current], Proof.month_options(@inf)

    @inf.statement_for(current).update_columns(review_status: "approved")
    assert_not @inf.proofs.new(kind: "feed", link: "https://instagram.com/p/x", month: current).valid?
    assert_empty Proof.month_options(@inf)
  end

  test "até o dia configurado do mês seguinte também aceita o mês anterior" do
    nov = Date.new(2026, 11, 1)
    dec = Date.new(2026, 12, 1)
    travel_to Date.new(2026, 12, 10)
    assert_equal [nov, dec], Proof.month_options(@inf)
    assert @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x", month: nov).persisted?

    travel_to Date.new(2026, 12, 11)
    assert_equal [dec], Proof.month_options(@inf)

    Setting.late_submission_day = 3
    travel_to Date.new(2026, 12, 3)
    assert_equal [nov, dec], Proof.month_options(@inf)
    travel_to Date.new(2026, 12, 4)
    assert_equal [dec], Proof.month_options(@inf)

    Setting.late_submission_day = 0
    travel_to Date.new(2026, 12, 1)
    assert_equal [dec], Proof.month_options(@inf)
  end

  test "mês anterior já aprovado não recebe mais envios, mesmo no prazo" do
    travel_to Date.new(2026, 12, 5)
    nov = Date.new(2026, 11, 1)
    @inf.statement_for(nov).update_columns(review_status: "approved")
    assert_equal [Date.new(2026, 12, 1)], Proof.month_options(@inf)
    assert_not @inf.proofs.new(kind: "feed", link: "https://instagram.com/p/x", month: nov).valid?
  end

  test "prazo configurável vai de 0 a 10" do
    assert_equal 10, Setting.late_submission_day
    assert_raises(ArgumentError) { Setting.late_submission_day = 11 }
    assert_raises(ArgumentError) { Setting.late_submission_day = "abc" }
    Setting.late_submission_day = "5"
    assert_equal 5, Setting.late_submission_day
    assert_equal Date.new(2026, 12, 5), Proof.submission_deadline(Date.new(2026, 11, 20))
  end

  test "stories: cada print conta como uma entrega" do
    proof = @inf.proofs.create!(kind: "stories", quantity: 5, images: [photo, photo, photo])
    assert_equal 3, proof.quantity
    assert_equal 3, @inf.statement_for(Date.current).tap { proof.approve!(by: users(:admin)) }.delivered_for("stories")
  end

  test "stories: prints adicionados depois também contam" do
    proof = @inf.proofs.create!(kind: "stories", images: [photo])
    proof.images.attach(photo)
    proof.update!(description: "mais um")
    assert_equal 2, proof.reload.quantity
  end

  def blob(content_type, size)
    ActiveStorage::Blob.create_and_upload!(io: StringIO.new("x"), filename: "f", content_type: content_type).tap { _1.update_column(:byte_size, size) }
  end

  test "vídeo aceita até 100 MB, foto continua até 25 MB" do
    assert @inf.proofs.new(kind: "stories", images: [blob("video/quicktime", 80.megabytes).signed_id]).valid?
    assert_not @inf.proofs.new(kind: "stories", images: [blob("video/mp4", 101.megabytes).signed_id]).valid?
    assert_not @inf.proofs.new(kind: "stories", images: [blob("image/jpeg", 26.megabytes).signed_id]).valid?
  end

  test "feed: continua uma entrega por envio" do
    assert_equal 1, @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x", quantity: 4).quantity
  end

  test "não aceita canal não contratado" do
    assert_not @inf.proofs.new(kind: "tiktok", link: "https://tiktok.com/x", images: [photo]).valid?
  end
  test "avaliação da entrega aceita 1 a 5 e é limpa ao reabrir" do
    proof = @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x")
    [0, 6, "1.5"].each do |rating|
      assert_raises(ActiveRecord::RecordInvalid) { proof.approve!(by: users(:admin), delivery_rating: rating) }
      assert proof.reload.pending?
    end
    proof.approve!(by: users(:admin), delivery_rating: 5)
    assert_equal 5, proof.reload.delivery_rating
    proof.reopen!(by: users(:admin))
    assert_nil proof.reload.delivery_rating
    proof.approve!(by: users(:admin), delivery_rating: 1)
    assert_equal 1, proof.reload.delivery_rating
  end

  test "apagar, recusar ou reabrir a comprovação que fechou o mês reabre o mês" do
    travel_to Date.new(2026, 12, 18)
    @inf.update!(stories_goal: 0)
    admin = users(:admin)

    %i[destroy reject reopen].each do |action|
      proof = @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x")
      proof.approve!(by: admin)
      statement = @inf.statement_for(Date.current)
      assert statement.reload.approved?, "#{action}: o mês deveria fechar com a meta cumprida"
      assert_empty Proof.month_options(@inf)

      case action
      when :destroy then proof.destroy!
      when :reject then proof.reject!(by: admin, note: "link indisponível")
      when :reopen then proof.reopen!(by: admin)
      end

      assert statement.reload.review_open?, "#{action}: o mês deveria voltar para conferência"
      assert_equal [Date.current.beginning_of_month], Proof.month_options(@inf), action.to_s
      assert @inf.proofs.new(kind: "feed", link: "https://instagram.com/p/y").valid?, action.to_s
      @inf.proofs.destroy_all
    end
  end

  test "mês aprovado manualmente ou já pago não reabre ao apagar uma comprovação" do
    travel_to Date.new(2026, 12, 18)
    @inf.update!(stories_goal: 0)
    admin = users(:admin)
    proof = @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/x")
    other = @inf.proofs.create!(kind: "feed", link: "https://instagram.com/p/z")
    proof.approve!(by: admin)
    other.approve!(by: admin)
    statement = @inf.statement_for(Date.current)
    statement.mark_paid!(by: admin)
    proof.destroy!
    assert statement.reload.approved?, "mês pago não reabre"

    statement.update_columns(payment_status: "open")
    statement.reopen!
    statement.approve!(by: admin, amount: 500, note: "Combinado à parte")
    other.destroy!
    assert statement.reload.approved?, "aprovação manual não reabre"
  end
end
