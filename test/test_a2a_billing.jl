using Test
using DataFrames
using SQLite
using HTTP

isdefined(Main, :_a2a_public_url) || include(joinpath(@__DIR__, "..", "a2a_server.jl"))

@testset "A2A billing" begin
    db = SQLite.DB(":memory:")
    _billing_init_db!(db)

    @test _a2a_auth_scheme() == (_a2a_public_mode() ? "none" : "bearer")

    status = _a2a_billing_status_payload(db, "")
    @test haskey(status, "billing_enforced")
    @test status["auth_scheme"] == _a2a_auth_scheme()

    created = _a2a_create_key_payload(db, Dict{String,Any}(
        "create_checkout" => false,
        "label" => "Launch customer",
        "plan" => "starter",
    ))
    @test length(created["api_key"]) >= 16
    @test created["account"]["label"] == "Launch customer"

    updated = _a2a_update_key_payload(db, Dict{String,Any}(
        "api_key" => created["api_key"],
        "subscription_status" => "active",
        "notes" => "paid",
    ))
    @test updated["account"]["subscription_status"] == "active"
    @test updated["account"]["notes"] == "paid"
end

@testset "A2A public listener requires credentials" begin
    withenv("A2A_API_KEY" => "", "A2A_ADMIN_KEY" => "") do
        @test isnothing(_a2a_validate_public_bindings!("127.0.0.1", "localhost"))
        @test_throws ErrorException _a2a_validate_public_bindings!("0.0.0.0", "127.0.0.1")
        @test_throws ErrorException _a2a_validate_public_bindings!("127.0.0.1", "::")
    end

    withenv("A2A_API_KEY" => "test-key", "A2A_ADMIN_KEY" => "") do
        @test isnothing(_a2a_validate_public_bindings!("0.0.0.0", "127.0.0.1"))
    end
end


@testset "Stripe checkout payment-state error handling" begin
    db = SQLite.DB(":memory:")
    _billing_init_db!(db)

    unpaid = _a2a_apply_checkout_completed!(db, Dict{String,Any}(
        "id" => "cs_test_unpaid",
        "payment_status" => "unpaid",
        "mode" => "subscription",
    ))
    @test unpaid["pending"] == true
    @test unpaid["reason"] == "payment not complete"
    @test !haskey(unpaid, "api_key")
    @test _a2a_find_account_by_session(db, "cs_test_unpaid") === nothing

    missing_status = _a2a_apply_checkout_completed!(db, Dict{String,Any}(
        "id" => "cs_test_missing_status",
        "mode" => "subscription",
    ))
    @test missing_status["pending"] == true
    @test missing_status["reason"] == "missing payment_status"
    @test _a2a_find_account_by_session(db, "cs_test_missing_status") === nothing

    @test_throws ErrorException _a2a_apply_checkout_completed!(db, Dict{String,Any}(
        "payment_status" => "paid",
    ))

    paid = _a2a_apply_checkout_completed!(db, Dict{String,Any}(
        "id" => "cs_test_paid",
        "payment_status" => "paid",
        "mode" => "subscription",
        "customer" => "cus_test_paid",
        "subscription" => "sub_test_paid",
        "customer_details" => Dict{String,Any}("email" => "buyer@example.test"),
    ))
    @test paid["pending"] == false
    @test !isempty(paid["api_key"])
    @test paid["reused"] == false

    retry = _a2a_apply_checkout_completed!(db, Dict{String,Any}(
        "id" => "cs_test_paid",
        "payment_status" => "paid",
        "mode" => "subscription",
        "customer" => "cus_test_paid",
        "subscription" => "sub_test_paid",
        "customer_details" => Dict{String,Any}("email" => "buyer@example.test"),
    ))
    @test retry["api_key"] == paid["api_key"]
    @test retry["reused"] == true
end


@testset "Stripe webhook delayed-payment lifecycle" begin
    secret = "whsec_unit_test_only"
    function signed_test_request(event, secret)
        payload = JSON.json(event)
        timestamp = round(Int, time())
        signed = string(timestamp, ".", payload)
        signature = bytes2hex(SHA.hmac_sha256(Vector{UInt8}(codeunits(secret)), Vector{UInt8}(codeunits(signed))))
        return HTTP.Request("POST", "/webhooks/stripe",
            ["Stripe-Signature" => "t=$(timestamp),v1=$(signature)"], payload)
    end

    db = SQLite.DB(":memory:")
    _billing_init_db!(db)
    session = Dict{String,Any}(
        "id" => "cs_test_delayed_payment",
        "payment_status" => "unpaid",
        "mode" => "subscription",
        "customer" => "cus_test_delayed",
        "subscription" => "sub_test_delayed",
    )

    withenv("A2A_STRIPE_WEBHOOK_SECRET" => secret) do
        completed = Dict{String,Any}(
            "id" => "evt_test_checkout_pending",
            "type" => "checkout.session.completed",
            "data" => Dict{String,Any}("object" => session),
        )
        pending_response = _handle_stripe_webhook(signed_test_request(completed, secret), db)
        @test pending_response.status == 200
        pending_body = JSON.parse(String(pending_response.body))
        @test pending_body["pending"] == true
        @test _a2a_find_account_by_session(db, "cs_test_delayed_payment") === nothing

        paid_session = copy(session)
        paid_session["payment_status"] = "paid"
        succeeded = Dict{String,Any}(
            "id" => "evt_test_checkout_paid",
            "type" => "checkout.session.async_payment_succeeded",
            "data" => Dict{String,Any}("object" => paid_session),
        )
        paid_response = _handle_stripe_webhook(signed_test_request(succeeded, secret), db)
        @test paid_response.status == 200
        paid_body = JSON.parse(String(paid_response.body))
        @test paid_body["pending"] == false
        @test _a2a_find_account_by_session(db, "cs_test_delayed_payment") !== nothing

        failed = Dict{String,Any}(
            "id" => "evt_test_checkout_failed",
            "type" => "checkout.session.async_payment_failed",
            "data" => Dict{String,Any}("object" => Dict{String,Any}("id" => "cs_test_failed")),
        )
        failed_response = _handle_stripe_webhook(signed_test_request(failed, secret), db)
        @test failed_response.status == 200
        failed_body = JSON.parse(String(failed_response.body))
        @test failed_body["license_issued"] == false
        @test _a2a_find_account_by_session(db, "cs_test_failed") === nothing
    end
end
